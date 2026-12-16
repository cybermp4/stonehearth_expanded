# Graphics options (branch `graphics`)

Options added to the game's own graphics settings tab, in an "Expanded graphics" block that looks like the rest of the
screen (sliders with a description line). Every option is **at its stock value by default**. User decision
2026-11-18 ~22:10: the block is shown by default (`gfx=1`, flipped on main together with the settings mod), with
every option still off. With `gfx=0` the block is not shown and none of the hooks below are installed.

1. **Render scale + upscaler**: the 3D view renders at 50-100 % of the window (slider: 100 / 90 / 85 / 75 / 67 /
   50) and is upscaled back to the window with an edge-adaptive filter. The UI stays at full resolution.
   No extra sharpening (user: keep the game's own look).
2. **Frame rate limit**: no cap / 30 / 60 / 90 / 120 / 144 / 165 / 240.
3. **VSync**: no new control. The game's own "Enable VSync" box now works, once the player has changed it in the
   settings screen (see below).
4. **Particles**: full (stock) / reduced (50 %) / minimal (25 %) / off.
5. **Ambient occlusion detail** (slider, **option, off by default, user 2026-11-18**: dropped earlier the same day,
   brought back ~23:45 with "Yes, as an option" and "make it a slider"): Game default (the stock pass, pipeline
   byte-identical) / Enhanced: soft / medium / strong, a replacement for the game's own SSAO pass with softer, more
   detailed shading in corners and under objects. GPU cost per step: see the table below (AO steps). It only replaces
   the game's pass, so it needs the game's own "Enable Ambient Occlusion" on and the fallback renderer off; otherwise
   the slider is greyed out with that reason (the chosen step is kept). Comparison (medium): `docs\img\ao_compare.png`.
   - **Since 2026-11-20 the Settings row is Game default / Enhanced only** (user: "Just change the setting to Game
     Default/Enhanced"). **Enhanced = medium (`ao_quality` 2), the user's decision of 2026-11-21** (asked whether
     strong would be better: "Enhanced = MEDIUM").
   - The step behind Enhanced is set in one place, `gfx.h` `kAoOn` (2). The hook sends it to the settings screen with
     its availability reply (`anim=1_a2`; it also sent `_g3` for GI until GI was removed), and the UI uses 2 if a
     reply has none. Enhanced = strong is a one-line hook change (`kAoOn = 3`) and needs no smod rebake.
   - A saved older step (1 / 2 / 3) is Enhanced: the UI shows and saves it as `kAoOn`, and the hook reads any saved
     value > 0 as it. The grey-out rule is unchanged.
   - Test scripts can still set every step through the gfx command (`_a<n>`) or features.ini `gfx_ao`.

   | Step | Samples | Radius (blocks) | Strength | GPU ms at 2560x1441 (AO + blur/apply) | vs the game's pass |
   |---|---|---|---|---|---|
   | Game default | 8 | 0.5 x model scale | subtract | 0.092 + 0.060 = 0.152 | - |
   | soft | 8 | 0.8 | 0.50 | 0.259 + 0.120 = 0.379 | +0.23 |
   | medium | 12 | 0.9 | 0.65 | 0.392 + 0.116 = 0.508 | +0.36 |
   | strong | 16 | 1.2 | 0.80 | 0.596 + 0.121 = 0.717 | +0.57 |
   Offline timing (`hook/test/gfx_shader_test.cpp`, synthetic voxel G-buffer, RTX 5070 Ti, best of 30); the
   in-game cost depends on the scene and is checked with screenshots in the next game slot.
6. ~~**Global Illumination**~~ - **REMOVED 2026-11-20** (play-test note 18). The user, during the play test: "Global
   Illumination casts these weird shadows on every entity I think maybe I want to remove this", then "I think we just
   remove Global Illumination in general".
   - **The code is archived on branch `archive/gi`** (at b29d915, main just before the removal): the `gfx.h` GI stage
     (`kGiSteps`, `kGiOn`), `shaders\stonehearth_expanded\gi.shader` + `gi_apply.shader`, the material contexts `SHEXP_GI` /
     `SHEXP_GI_APPLY`, the Settings row and the GI tests. None of it is in main any more.
   - Main now: no Settings row, and the hook never builds a GI stage. A saved `stonehearth_expanded_gfx.gi_quality` and a gfx
     command's `_g<n>` are ignored (the saved value stays in the file, unread). The `gfx_gi` features.ini override is
     gone.
   - What follows is the history of the option while it existed.

   History: a slider (option, off by default, user 2026-11-18/19 "AO slider and GI", name "Global Illumination"):
   Off (pipeline byte-identical) / Subtle / Normal / Strong.
   - **Since 2026-11-20 the Settings row is Off / On only.** The user's decision after the GI screenshots ("maybe we
     only do on/off for GI since its not really noticeable"; "Yes, On = Strong"). On saves `gi_quality` 3 (`kGiOn`),
     the Strong step below.
   - A saved 1 / 2 from before is treated as On. The UI shows and saves it as 3, and the hook reads any saved value
     > 0 as `kGiOn` (`read_settings`), so it is On from start-up even before the settings screen opens.
   - Test scripts can still set every step through the gfx command (`.../gfx/..._g<n>`) or features.ini `gfx_gi`.
   - The steps, measured below: a **screen-space approximation**: one
   bounce of diffuse light between surfaces that are on screen, e.g. a sunlit wall brightening and tinting the ground
   next to it, coloured light from lava and fires on nearby walls. Only on-screen surfaces can bounce light (it fades
   at the screen edges and misses what is hidden or behind the camera), and it is soft by design (no history buffers
   in this engine). Needs the fallback renderer off (no G-buffers there); independent of the game's ambient occlusion.
   Written for this project from the published idea of image-space indirect light; no third-party shader code.

   | Step | Samples | Radius (blocks) | Strength | Wall-leak check (depth march) | GPU ms at 2560x1441 (gather + apply) |
   |---|---|---|---|---|---|
   | Subtle | 8 | 2 | 1.0 | no | 0.207 + 0.218 = 0.425 |
   | Normal | 12 | 3 | 2.0 | 4 steps | 0.315 + 0.220 = 0.536 |
   | Strong | 16 | 4 | 3.0 | 6 steps | 0.426 + 0.221 = 0.647 |
   Same offline timing (2026-11-19, after the dotted-pattern fix: the apply pass is a 5x5 box instead of a 4x4 tent,
   +0.03 ms; before: 0.394 / 0.504 / 0.617). GI adds its whole cost (the game has no pass it replaces); +7 MB VRAM for the half-res target at
   2560x1441. On this PC the game is CPU-bound (GPU idle 25-60 %), so no FPS change is expected here.

   **In game** (100 save, 2560x1441, paused, camera on the town banner; ambient occlusion and GI checked separately):

   | | GPU per frame | Visible change vs the same view with the option off |
   |---|---|---|
   | AO soft / medium / strong (run `20261119_011126`, stock 4.03 ms) | +0.07 / +0.11 / +0.16 ms | mean brightness +1.4 levels vs the stock pass (multiply instead of subtract), 7.4 % of pixels; each step darker (-0.17 / -0.33) |
   | GI subtle / normal / strong (run `20261119_012538`, off 2.79 ms) | +0.34 / +0.41 / +0.51 ms | mean +0.13 / +0.28 / +0.48 levels, pixels changed by more than 6 levels 0.2 / 0.9 / 2.6 %; GI off before and after identical (0.00) |

   FPS unchanged in both runs (CPU-bound). Where GI shows: shaded sides and inner corners of a tree trunk filled with
   warm bounced light, vertical terrain step faces tinted by the sunlit grass, lighter bands on the grass at the foot of
   sunlit step faces (Strong: pronounced). Images: `docs\img\gi_check2\` (`gi_steps_tree.png`, `gi_steps_terrain.png`,
   `diff_x3_gi_strong_minus_off.png`), first check and AO: `docs\img\ao_gi_check\`.

   **Dotted pattern at Strong: fixed (2026-11-19).** The faint 8-pixel mottling came from the apply pass: its 4x4 tent
   filter gave gi.shader's 16 interleaved rotations unequal weights (one tap column had weight 0), so part of the 4x4
   pattern and its sample noise survived, and Strong multiplies it by 3. Now a joint-bilateral box exactly 4 half-res
   texels wide, centred on the pixel (5x5 taps, outer taps partly covered): every rotation gets the same weight, so on a
   flat surface the pattern cancels, and ~21 instead of ~7 taps carry real weight. Same samples, +0.03 ms. Offline
   check (`gfx_shader_test`: a flat or sloped surface whose half-res GI image is only the 4x4 rotation pattern,
   amplitude 0.2): residual max 0.0000 / 0.0001 with the box, 0.0133 with the previous tent (6.7 % survived). In game
   (run `20261119_061927`, same banner view as the previous run): Strong mean change where GI shows 3.37 -> 3.32
   levels (effect kept), high-pass noise RMS 1.78 -> 1.51, local 8-pixel pattern 0.214 -> 0.139 (control period 7:
   0.158 -> 0.123); Normal 0.191 -> 0.136. GPU per frame: normal +0.44 ms, strong +0.54 ms (day). Image:
   `docs\img\gi_night\pattern_fix_strong.png` (crop x3 + high-pass x8, previous vs new).

   **Night** (same run, a copy of the 100 save, clock set to 22:15 with `stonehearth:set_time` and run 60 s, paused at
   23:59; banner view): GI subtle / normal / strong +0.37 / +0.46 / +0.54 ms; mean +0.03 / +0.08 / +0.14 levels,
   pixels changed by more than 6 levels 0.00 / 0.00 / 0.06 %; off before and after identical. Only faint moonlight
   bounce on step faces, tree roots and one wall; no halo around the magic particle effect at the banner (particles
   are not in the G-buffer or the Emissive target, so they never feed GI), no light on the large shadowed block next
   to lit ground (no leak). Fire light reaches GI only through the light buffer (lamps and fire pits are point
   lights) and through glowing voxels (the Emissive target holds only `glowy_voxel` geometry drawn depth-tested, so its
   pixels sit at their own surface depth). This save has no lava.

   **Night at a fire** (run `20261119_063602`, same setup, camera on the town hearth (`-LookAt hearth`), lit, with
   two lanterns at a doorway in view; clock 23:58): GI normal / strong +0.48 / +0.58 ms; mean +0.09 / +0.14 levels,
   more than 6 levels 0.03 / 0.22 % of pixels; off before and after identical. Where it shows: the hearth pedestal's
   side faces pick up a soft teal glow from the fire-lit top, the plaza step edges and the inner sides of the stone
   frames facing the lit floor brighten slightly, a faint warm bounce on the stair risers under the lanterns. No halo
   in the air around the fire, nothing on surfaces facing away, no light through walls. At x8 gain the far ground
   shows +-1-level rounding streaks (invisible at x1). Verdict: looks right. Images: `docs\img\gi_night\`
   (`hearth_night_gi_steps.png`, `lanterns_night_gi_steps.png`, `diff_x8_hearth_night_gi_strong_minus_off.png`).

Dropped on the user's call: sharpening, depth of field, colour grading, anisotropic texture filtering (no visible
effect: the game already asks for 8x), a second VSync control, and our own "graphics memory used" line
(`mods/stonehearth_expanded_settings`, baked, shows video memory + RAM bars for game + UI host instead).

**Cost with every option at its default (`gfx=1`)**: the pipeline text is passed through byte-identical (no extra
pass, no extra render target); the particle and icon-size hooks are not installed until the player uses those
options; no background thread; no files written. Per frame: the `SwapBuffers` wrapper (a few integer compares, one
`QueryPerformanceCounter`, an uncontended shared lock). Once a second: a timestamp check of `user_settings.json`
(skipped with `SHEXP_NO_USER_SETTINGS=1`). Frame statistics and test screenshots only with `gfx_diag=1`.

The upscale shader was written for this project from the published description of the technique (edge-adaptive
Lanczos-style upscaling). No third-party shader code was downloaded or copied, and
nothing comes from the AOC mod.

## Fallback renderer white dots (`gfx_light_once` on by default since 2026-11-22, `gfx_seam_fill` opt-in; play-test note 9)

**The bug.** With the game's "fallback renderer" (low quality, `pipelines/forward.pipeline.xml`) the user saw white
dots, mostly along block edges. Lone bright pixels in the play-test repro screenshots (run `20261120_174319`,
`scratchpad dotcount.ps1`): 21 in the normal renderer, **493 in the fallback** (20 near-white), 72 with the normal
renderer's MSAA off. Where a large greedy-meshed voxel face meets smaller ones (a T-junction), the rasterizer does not
split the pixels on the shared edge cleanly between the faces, and the dots are of two kinds:
- **Lit twice (most of them).** Both faces cover the pixel at the same depth. The fallback pipeline lights in a forward
  light loop: per light, every face in view is drawn again with `DIRECTIONAL_LIGHTING_FORWARD`
  (`states/voxel/add.state`: BlendMode Add, depth test, no depth write) and added to the image. So such a pixel gets
  every light twice and is exactly its colour x 2. Round 3 (run `20261121_124448`, 200 save, `scratchpad
  dotratio.ps1`): **315 of 494** lone bright pixels are their neighbours' colour times k with k = 2.00 / 2.00 / 2.00 in
  the three channels (more with a saturated channel). They lie on the surface, so no depth test can find them
  afterwards.
- **Cracks (a minority).** No face covers the pixel, and what is behind shows through: the sky (drawn first in this
  pipeline) or terrain a block or two farther back.
- The high-quality pipeline lights each pixel once in screen space (deferred) and runs SMAA, so it has neither. The
  stock `tjunctionfix.shader` only covers the selection outline buffer, not the scene.

**Fix 1, at the source: `gfx_light_once`** (`gfx.h` light_once, `client_perf.h` `lo_before_light`). Round 4's per-light version blackened the LOD
cross-fade band (see "In game"); now cleared **per light and per LOD**: round 5 passed (only the doubled pixels change).
**On by default since 2026-11-22** (`gfx_light_once=1`, user decision 15, after the play test marked it Fine);
`gfx_light_once=0` turns it off. `gfx_seam_fill` stays opt-in.
- Our voxel and structure materials (`patches/smod`, baked into stonehearth.smod) draw `DIRECTIONAL_LIGHTING_FORWARD`
  with `states/voxel/add_once.state`, a **byte copy** of add.state. Every other line of the two materials is stock, and
  `building_unfocused` is left as it is (it has no depth pre-pass, so "once" would change its look). Without the switch
  nothing changes.
- No Radiant file ships for this (distribution rule, 2026-11-21). The two material copies under `patches/smod` are
  dev-only sources: the launcher ships every `patches/smod` file as a byte-exact line diff against the player's own
  file (`launcher/src/LineDiff.cs`, design LD5; base and result hashes checked), so the package holds only our one
  changed line. add_once.state is generated at bake time as a copy of the player's own add.state (`gen:`).
  `tools/make_light_once_material.ps1 -Material voxel|structure -Smod <original> -Check <copy or archive>` verifies
  a copy: it rebuilds the material from the original (only that one state reference changed; it refuses a material
  without exactly one `DIRECTIONAL_LIGHTING_FORWARD` context using add.state) and compares. It matches both copies
  byte for byte (voxel sha256 6a0f4fcb..., structure a6167470...).
- With `gfx_light_once=1` (needs `gfx=1`) the hook:
  - finds that one state resource (ShaderStateResource vtable 0x1CFA6A8: load slot 4 = 0x12EEFE0, dtor slot 0 =
    0x12EED70; type 13, name `states/voxel/add_once.state`) and sets its stencil test to **Equal 0, Keep_Keep_Inc**
    (fields +0x74 / +0x78 / +0x7C, which Horde's setMaterialRec 0x129FE80 applies on every material switch);
  - clears the stencil to 0 right before **each LOD pass of each light** the forward light loop draws with that
    context. The per-light callback 0x1286930 (light context `LightNode +0x938` + "_" + the loop's suffix; only
    forward.pipeline's loop has the default suffix `FORWARD`) calls drawGeometry 0x12935D0, which with the default lod
    -1 draws a LOD 0 pass on frustum slice [start, 0.41] and then a LOD 1 pass on [0.39, end], each through 0x1294070
    (sets `lodLevels` via 0x12A1B90 -> Renderer +0x444, uploaded by commitGeneralUniforms 0x128D600, then draws its
    queue). The hook on 0x1294070 clears while an armed light draws. These are the only 3 calls of 0x1294070.
- So the first face that passes the depth test lights the pixel and sets its stencil to 1; a second face of the same
  LOD at the same depth is rejected. Each light adds exactly once per pixel and LOD, as everywhere else on the face.
- Why per light: the game has **two directional lights at once** (sun and moon, `sky_renderer_service.lua`
  `add_celestial`; its comment says the low-quality renderer relies on that). A single "once" for the whole loop
  would drop the second light everywhere. (The first plan, a stencil reset in the depth pre-pass only, had that flaw
  and was dropped before any test.)
- Why per LOD: `dir_lighting_f.shader` scales each LOD's light by a distance weight (LOD 0 and LOD 1 add up to 1
  across the blend band) and objects that span the slices are drawn in both passes. With one clear per light the LOD 0
  pass took every pixel first, also where its weight is 0, and the LOD 1 pass was rejected: the far terrain went black.
- Safety:
  - The stencil fields are only set from the forward light hook, and only when the LOD queue hook (the clear) is in place; the dtor hook
    forgets the resource. Fields that are not add.state's 0 / 0 / 0 are refused.
  - Render targets are DEPTH24_STENCIL8 (RenderDevice init, GL >= 3). The window uses GLFW's default 8 stencil bits (the
    engine sets no stencil hint). With no stencil buffer the test always passes: stock lighting. The hook logs the bits
    at the first clear.
  - The high-quality pipeline, the water pass (`WATER`) and the portraits (`PORTRAIT`) never draw that context, so they
    are not touched.
  - Omni (point) lights still use add.state, so near torches a T-junction pixel still gets that light twice (not
    measured; it would need a clear per point light, up to 350 of them).
- Cost: 4 stencil clears per frame (2 lights x 2 LODs), a stencil test in the light pass, no memory.
- Tests only (`gfx_diag=1`): a file `gfx_light_once.req` ("0" / "1") in the run folder switches it at run time, so one
  paused scene can be shot both ways.

**Fix 2, cracks: `gfx_seam_fill`** (`gfx.h` `seam_fill` / `seam_chain`, `shaders/stonehearth_expanded/seamfill.shader`, material
context `SHEXP_SEAMFILL`).
- With `gfx_seam_fill=1` the fallback pipeline renders its 3D part into `ShExpFwd` (RGBA8 + depth, as the render-scale
  path already does; the fallback has no MSAA to lose).
- A `ShExpSeamFill` stage before `AlwaysOnTop` then writes the window: below 100 % it writes `ShExpSeam`, which the
  upscale reads. The UI is drawn after it and never touched.
- Per pixel it reads the depth (`bufIndex 32`) as a value proportional to the view distance (1 / (1 - d)).
- A **hole** is a pixel, looked at against its two neighbours along a row or a column, that is:
  - between two neighbours **on one surface**: within 25 % of each other in distance;
  - **a bright outlier**: its luma above theirs by more than 30 levels, while theirs agree within 20 levels;
  - **behind both neighbours** by 0.3 %. Behind only their midpoint (round 2's rule) is not enough: the far side of an
    ordinary depth step, e.g. a raised voxel's edge, is that too (the offline test caught one such false fill).
- A hole gets the neighbours' average colour, but only if the run of holes along the gap is at most 3 pixels. Every
  other pixel is passed through unchanged.
- Real 1-pixel details are protected:
  - Thin poles, rails, fence posts and bright glints on a surface are not behind their surroundings, so they are
    never holes. Nor are eyes, gems, window lights or lit-twice pixels: they lie on their face.
  - A real 1-pixel gap (between fence posts, a sky slit between two walls) is a long continuous line, so it is not
    filled.
  - An inside corner (also slightly behind its neighbours) has two differently shaded faces, or no outlier colour, so
    it is left alone.
- A colour rule for the lit-twice dots ("neighbours' colour x 1.6 .. 2.5 in every channel") was tried and dropped: a
  colour-only simulation on the round-3 screenshot (`scratchpad litsim.ps1`) would have touched ~450 other pixels, 216
  even on a clean high-quality image. Fix 1 removes them exactly instead.
- Memory: the extra window-size RGBA8 + depth target exists only while the switch is on and the fallback renderer
  runs (about 16 MB at 1920x1080, 29 MB at 2560x1441). With the switch off the fallback pipeline is the stock text.
- The high-quality pipeline is never changed by it.

**Offline checks** (2026-11-21, RTX 5070 Ti, 2560x1441):
- `gfx_transform_test` (real stock pipelines), ALL OK:
  - seam fill at 100 % (straight to the window) and at 75 % (seam fill -> `ShExpSeam` -> upscale, both before
    `AlwaysOnTop`);
  - colour + depth bindings;
  - the high-quality pipeline unchanged, and the fallback unchanged with the switch off;
  - light_once on a fake state resource: found by type + name (also with a path in front), armed once to 3 / 1 / 0
    and kept, back to 0 / 0 / 0 on the test request and armed again, left alone when unloaded, with other stencil
    values or with the switch off, forgotten by its own dtor (not another's), and only add_once.state recorded by
    the load hook.
- `gfx_shader_test`, seam fill:
  - the pass costs **0.045 ms**;
  - synthetic terrain with cracks: showing the sky (dotted horizontal / vertical runs of 1-3 pixels, a diagonal run,
    single pixels), pale dots 2 % behind a dark cliff face at every block corner, cracks 3 blocks behind a steeply
    slanted face. Result: **835 of 835 crack pixels filled** (bright dot gone, luma -30 or more);
  - **0 other pixels changed**: a thin pole across the horizon, a thin rail, a fence of 1-pixel posts with 1-pixel
    gaps, long 1-pixel gaps (sky or farther terrain behind), a 2-pixel gap, inside corners (between two differently
    shaded faces and between two faces of one colour), bright glints in front of a surface, lit-twice dots (x 2,
    one row with a saturated channel), white eyes on skin, a x1.3 lighter voxel next to a depth step and a blue gem
    on grey all stay byte-identical.
- `gfx_shader_test`, light once model (512x128, D24S8, the engine's order: LOD 0 depth pre-pass, then per light
  (sun + moon) a LOD 0 pass and a LOD 1 pass with complementary weights across a blend band, added; T-junction doubles
  as same-depth slivers in both LODs, before and after the face, also on a house in front):
  - stock: 4179 of 6558 visible doubled pixels brighter than expected (the rest have weight 0), **0 other pixels
    differ**;
  - stencil cleared before every LOD pass: **0 pixels differ** from the expected image (no doubles, all else stock);
  - stencil cleared only before every light (6287e04): 29680 pixels much darker - the round-4 bug, reproduced.

**In game:**
- Round 1 (run `20261121_114107` and following, main e4b79f0, 100-save copy, banner view): inconclusive. That view
  had only 21 lone bright pixels with the switch off, so there was nothing to fix.
- Round 2 (runs `20261121_122650` .. `123615`, 200-save copy at its own camera as in the repro), first seam fill
  ("5 % farther than both neighbours"): off 492 / 492, on 485 / 488 (19 dots gone, 476 of 492 byte-identical).
  The crops showed pale dots every few pixels along the block corners of dark cliff faces.
- Round 3 (runs `20261121_124448` .. `125412`, same setup), seam fill with the midpoint rule: off **494 / 489**, on
  **479 / 479**. Only ~10-15 dots gone. The colour ratios (`dotratio.ps1`) then showed why: most dots are lit
  twice, not cracks. That led to fix 1.
- Round 4 (runs `20261121_132853` seam fill off, `133221` seam fill on, `133551` high-quality; main 3ed8236; same
  200-save setup; `gfx_light_once=1`, switched off / on in the same paused scene, which is byte-identical by itself):
  - **Broken: a large band of mid-distance terrain and the town turns black** (647k pixels change, on average to 15 %
    of their brightness). Cause: the voxel forward shader cross-fades two levels of detail. Every object is drawn as LOD 0
    and LOD 1, each scaled by a distance weight (in `dir_lighting_f.shader`), and the additive sum
    blends them. With "first fragment wins", whichever LOD is drawn first takes the pixel; in the band where its
    weight is 0 nothing is lit. So the stencil must be per LOD, not per light.
  - Dots: 494 -> 37, but only **77** of the gone ones were fixed cleanly (neighbours unchanged, e.g. a path edge in the
    near area, `note9_round4_lightonce_clean_x6.png`); ~390 vanished with the area around them.
  - High-quality renderer with the switch on: never armed, no stencil clear, on / off byte-identical (21 dots both).
  - Fix (coordinator decision 2026-11-21: exact, no look change): clear per light AND per LOD. The LOD passes are
    whole, sequential passes inside drawGeometry, so no per-draw state is needed.
- Round 5 (main e5aed55 = per-LOD clears; runs `20261121_135047` fallback, `135415` fallback + seam fill, `135743` high
  quality; same 200-save setup, off / on in the same paused scene, each byte-identical by itself):
  - fallback: lone bright pixels **490 -> 65**; 426 of them gone cleanly (neighbours unchanged), 5 with a changed
    neighbour, 6 new. Only **1372 pixels change**, all darker or equal, on average to 0.51 / 0.54 / 0.52 of their value
    (r / g / b): exactly "lit twice -> once". The change mask shows single pixels only, no area.
  - fallback + seam fill: **480 -> 47** (434 clean); 1372 pixels change, 3 slightly brighter (the seam fill now fills a
    crack next to a fixed pixel). The cliff faces are clean: the crack pixels that showed grass behind the face were
    hidden under the doubled light before, now the seam fill catches them.
  - high quality with the switch on: never armed, no stencil clear, on / off **byte-identical** (19 dots both).
  - Crops in the coordinator's notes folder: `note9_round5_cliff_lightonce_x8.png`,
    `note9_round5_cliff_lightonce_plus_seamfill_x8.png`, `note9_round5_cliff2_lightonce_x8.png`, `note9_round5_path_x6.png`,
    `note9_round5_frame_offtop_onbottom.png`.
- Play test 2026-11-22 (the user, with `gfx_light_once=1` and `gfx_seam_fill=1`): marked Fine. User decision 15:
  `gfx_light_once` on by default (main fd0a0d6); `gfx_seam_fill` stays opt-in.

## Longer sliders and the "Expanded" preset (1.1.2, user 2026-12-15)

| Slider | Base game | ACE | 1.1.1 | 1.1.2 |
|---|---|---|---|---|
| Maximum Number of Lights | 250 | 250 | 400 | **350** |
| Maximum Number of Shadows | 16 | 16 | 20 | **25** |
| Draw Distance | 1000 | 2000 | as the game / ACE | **2500** |

- app.js `_shexpGfx`, table `SLIDERS`. The game makes its sliders in `_updateGfxTabPage`, each time its saved values
  arrive, and jQuery UI trims a value above the slider's max then. Right after that call we raise the max and, if the
  saved value was above the old max, show it again. A saved value above ours (1.1.1's 351 to 400 lights) is shown as 350,
  and the "unsaved changes" check gets the same number.
- **Draw distance:** `renderer.draw_distance` is the camera's far plane, read without a limit. The map is 1,280 blocks wide
  (5x5 tiles of 256), 1,810 from corner to corner, so ACE's 2000 already shows nearly all of it and 2500 always shows all
  of it, also when zoomed far out beyond its edge. No memory; the sun's shadow layers are fitted to the land that is
  really visible (0x128F570), so a longer distance does not make shadows coarser.

**The presets**
- **Expanded**, after Ultra: shadow detail at the top of its slider, 350 lights, 25 shadows, draw distance 2500, ambient
  occlusion on and Enhanced, anti-aliasing, speech bubble icons, Particles Full, Distant detail Full, render scale 100 %,
  no fallback renderer. VSync, the frame limit, Animation and fullscreen are not picture quality and stay as they are.
- The game knows Custom (-1) and five presets. Expanded is saved as Custom; its button is on whenever all the values match,
  also after a restart. Clicking Custom keeps the values and shows Custom.
- **Particles follow the presets:** Min and Low = Minimal, Medium = Reduced, High, Ultra and Expanded = Full. "Off" stays the
  player's own choice. Also with "Use recommended graphics settings".
- Changing Particles or Ambient occlusion by hand switches the preset to Custom, as the game's own sliders do.
- Leaving Expanded for another preset puts Ambient occlusion, Distant detail and Render scale back to what they were when
  Expanded was picked (after a restart: the game's way).

**Another mod's graphics page** (AOC 1.0.0 draws its own page over the tab; the game's controls stay underneath and keep
their values): "Expanded" joins its preset row, before Custom, and 350 its lamp steps. They are copies of the page's own
buttons, found by the rows' ids, made when the page appears and again when it is redrawn. Picking Expanded also unticks
that page's switches which leave something out of the picture; its shadow type stays. Its Best look sets Particles to
Full, its Performance to Minimal. None of that mod's code is used.

Tests: `tools\settings_harness` (presets and sliders run ACE's own functions; `?foreign=page` = our stand-in for such a
page, `?lights=N`, `?draw=N`).

## Maximum Number of Shadows up to 25 (user request 2026-11-22: 20; 2026-12-15: 25)

The game's slider stops at 16 (ACE settings.js and stock settings.js, `max: 16`; the Ultra preset is 16). app.js
(`_shexpGfx`, `SLIDERS`) raises the slider's max to 25 once the game has made it and puts a saved 17..25 back,
which jQuery UI trims to 16 when the slider is made. Presets and later moves are the player's.

**Engine (decompile):**
- `renderer.max_shadows` (default 3) goes through `HordeRenderer::vfunc_15` to `EngineConfig::setOption` (0x122D6B0).
  Case 0x11 stores it at +0x28 with no range check.
- No fixed-size array or texture-unit limit:
  - the light list is a std::vector;
  - each lamp has its own cube map, sampled through one samplerCube on unit 12, one light at a time;
  - uniforms are set per light, and `shadowMats[4]` is only the sun's cascades.
- In the light loop (0x1291C30) the first max_shadows visible shadow-capable lights get their maps. The directional
  light counts as one, and lamps must be under 200 blocks away. The rest read a dummy "fully lit" cube.
- **No memory:** every light whose effect says `"shadows": true` gets its own map when it is made, whatever
  max_shadows is. The map is an R32F cube plus a depth texture, 2^max(q+3,6) px: 112 KiB per light at shadow quality
  1-3, 448 KiB at 4, 1.75 MiB at 5.
- **Frame time:** only re-rendering dirty cube faces, one pass (updateShadowMap 0x12A1C90) per face.
  - All 6 faces go dirty when the light is made, when it moves, or when its radius changes by more than 5.
  - One face goes dirty when a node overlapping it updates.
- Lights that cast shadows: firepits, braziers, fireplaces, hearths, shrine and fountain lights. ACE adds oil pots,
  snow lanterns and the miners' candle helmet. Ordinary lamps and lanterns cast none.

**Measured** (runs `20261122_061653` and `062217`, main fd8c41f, `tools\shadow_measure.ps1`):
- Setup: 200-save copy at its own camera, night (23:00), shadows at quality 4 (Ultra). max_shadows switched live
  16 / 20 / 16 / 20, 20 s each (first 3 s left out), while running and while paused, two launches. light_probe's
  shadow columns count the passes.
- Results (the cap never binds in this view):
  - 12 lights in view;
  - 1.0 shadow pass per frame, the directional light's (about 1.59 ms CPU per frame);
  - no lamp drew a pass.
- 16 vs 20: 7.52 vs 7.53 ms per frame running, 7.54 vs 7.52 paused; GPU 5.35 vs 5.36 ms. That is no difference.
- Raising the cap only costs anything when more than 15 shadow-casting lights are in view AND have dirty faces, e.g.
  many braziers or fireplaces with movement next to them, or many moving miners with candle helmets (6 passes per
  frame each while moving). That case was not measured. A lamp face is a small view (radius 5-16 blocks, 64-256 px),
  so a pass is far cheaper than the 1.6 ms directional pass, but this is an estimate.

## Shadows that never come back on (beta 2 S1, "Shadow settings keeps resetting?")

**Cause: a base-game bug** (also with ACE, whose settings screen is a copy). Nothing of ours writes the shadow values:
the hook and the launcher only read `user_settings.json`.
- The settings screen's `getGraphicsConfig` (stock and ACE) sends the on/off flag as `enable_shadows`.
- The engine's `radiant:set_config_options` (0x1F5720) reads that flag as **`shadows_enabled`** (a bool, defaulting to
  the current value). It reads no `enable_shadows`. Every other key the screen sends matches.
- So `renderer.enable_shadows` never changed from the screen. Once it was false in `user_settings.json`, the screen
  opened Shadow Detail at 0 every time: `fromResToVal(quality, false)` is 0.
- Moving the slider up then changed only `shadow_quality`: no shadows in the game, and 0 again at the next open.
- The user's file (beta 2, read only) is in exactly that state: `enable_shadows: false` with `shadow_quality: 1`, a
  pair the screen itself never writes.
- The "allowed" flag is not the cause. It is Renderer +0x47D, false only for OpenGL below 3.0 (0x1299D6D / 0x129F71C).

**Fix** (app.js `_shexpSettingsFixes`, with the other Settings-window fixes; it runs with every start of our package,
stock and ACE): `getGraphicsConfig` also returns `shadows_enabled` with the same value. `radiant:get_config_options`
answers `enable_shadows`, so `oldConfig` and the "unsaved changes" check are unaffected.

A file already stuck at `enable_shadows: false` opens at 0 once more. Setting Shadow Detail and pressing OK then sends
`shadows_enabled: true`, and it stays. Nothing is changed in anyone's file without their OK.

**Checks:** the settings harness, 55 checks: OK sends `shadows_enabled` = `enable_shadows`, true with the slider up and
false at 0. The engine side is from the decompile; not yet run in game.

## How the game renders (what we found)

- Horde3D is data-driven. `HordeRenderer::vfunc_15` (0x87B090) picks `pipelines/forward.pipeline.xml` (low quality)
  or `pipelines/forward_postprocess.pipeline.xml` (high quality, `renderer.use_high_quality`). Then it switches stages
  on or off by name through PipelineResource `setElemParamI(900, i, 0x386)` (vfunc_8). The stages it controls are
  `Collect SSAO` and `SSAO Contribution` (= `renderer.enable_ssao`), `FSAA` (SMAA, when `msaa_samples > 0`) and
  `Composite` (when `msaa_samples == 0`).
- **The game already has SSAO.** On the user's settings it is on (high quality + `enable_ssao`). Stock pass: 8
  samples, radius 0.5 x model scale, 5x5 blur, then *subtracted* from the light buffer. Its blur loop's
  condition also skips the whole middle row and column of the kernel, not only the centre. ACE ships its own copy of this shader (GLSL 4.1),
  with the same algorithm.
- Render targets already have a `scale` attribute, relative to the window (sky 0.125, bloom 0.25). The parser
  (0x12C2B80) reads `numColBufs`, `colBufN`, `depthBuf`, `depthBufAlias`, `format` (`RGBA8` / `RGBA16F` /
  `RGBA32F`), `maxSamples`, `width`, `height`, `scale` and `mipLevels`. `SwitchTarget` sets the viewport to the
  target's size, and `frameBufSize` follows it.
- High-quality pipeline memory at 2560x1441: 4x `RGBA32F` G-buffers plus depth, then `Final` / `Emissive` /
  `RGBA8_DepthAlias_Temp`, all `RGBA32F` despite the name, plus three small RGBA8 targets. That is about 132 bytes
  per pixel, roughly **487 MB of VRAM**, almost all of it in full-resolution float targets.
- Pipeline commands: `SwitchTarget`, `BindBuffer`, `UnbindBuffers`, `ClearTarget`, `DrawGeometry`, `DrawOverlays`,
  `DrawQuad`, `DrawSelected`, `DrawProjections`, `DoForwardLightLoop`, `DoDeferredLightLoop`, `SetUniform`
  (material input) and `BuildMipmaps`. Material JSON: `shaders` (context: `state` + `shader` [+ `inputs` bound to
  material inputs]), `samplers`, `inputs`.
- **The game's own VSync box does nothing on Windows 8 and later.** The game uses GLFW 3.0 (statically linked), and
  `glfwSwapInterval` there skips the call whenever DWM composition is on, which is always the case since Windows 8.
  So far the hook has seen no `wglSwapIntervalEXT` call from the game (box unticked in those runs; ticked is checked
  in the `vsync_on` run). The hook now sets the swap interval itself from the box.
- **The game already does GPU skinning** (bone index per vertex, joint matrices as uniforms), so "GPU animation" is
  already there.
- ACE replaces `shaders/fsquad_vs.glsl` with a GLSL 4.1-only version (`in`/`out` with no `#version`, so it only
  works after ACE's own `#version 410` line). Our shaders therefore have their own vertex shader and their own copy of
  `toCameraSpace`, so they work with and without ACE.

## Design

Hook `hook\src\gfx.h` (features.ini `gfx=1`, on by default since 2026-11-18) plus data files baked into `stonehearth.smod`:

| Part | Where |
|---|---|
| upscale shader | `patches\smod_new\stonehearth\data\horde\shaders\stonehearth_expanded\easu.shader` |
| AO + AO blur/apply | `...\shaders\stonehearth_expanded\ssao.shader`, `ao_blur.shader` |
| ~~GI gather + apply~~ (removed 2026-11-20) | on branch `archive/gi` only |
| material (contexts `SHEXP_EASU`, `SHEXP_SSAO`, `SHEXP_AO_APPLY`; the GI contexts were removed 2026-11-20) | `...\materials\stonehearth_expanded_post.material.json` |
| settings screen block | `patches\smod\stonehearth\ui\root\js\app.js` (`App._shexpGfx`) |
| new archive entries | listed in `patches\smod_add.txt` (`tools\smod_patch.ps1 -Build` appends them; sources in `patches\smod_new\`) |

- **Pipeline rewrite**: Horde3D `PipelineResource` vtable slot 4 (`load(data, size)`, RVA 0x12C2820, vtable
  0x1CF5D70) is replaced. With render scale 100 % and enhanced AO off, the text goes through unchanged
  (byte-identical stock pipeline). Otherwise:
  - high quality (`forward_postprocess`): `scale="S"` on GBuffers, Final, Emissive, Albedo, RGBA8_DepthAlias_Temp,
    RGBA8_Water_Temp, RGBA8_Temp and BlendWeights (the depth aliases must keep one size); `FSAA` and `Composite`
    write to a new `ShExpAA` target (scale S) instead of the window; a new stage `ShExpUpscale` after `Composite`
    upscales `ShExpAA` into the window;
  - low quality (`forward`): a new `ShExpFwd` target (scale S, with depth) for `Init` + `Starfield`, upscaled into
    the window before `AlwaysOnTop`;
  - enhanced AO (high quality only; the low-quality pipeline has no SSAO and stays untouched): inside `Collect SSAO`,
    the two `DrawQuad`s use our contexts (`SHEXP_SSAO`: 8 / 12 / 16 normal-oriented hemisphere samples on a
    golden-angle spiral, 4x4 interleaved rotation; `SHEXP_AO_APPLY`: 4x4 depth-aware blur, applied as a **multiply**,
    `states/voxel/mult.state`, instead of the stock subtract), and a `SetUniform shexpAo` (samples, radius, strength
    of the chosen step, `gfx.h kAoSteps`) is the first command of the stage. Nothing outside that stage changes; the engine's own
    `renderer.enable_ssao` still switches the stage, so with the game's AO off the option has no effect;
  - (removed 2026-11-20, kept as history; code on `archive/gi`) global illumination (high quality only): a new render target `ShExpGI` (RGBA16F, half the 3D view's resolution,
    about 7 MB at 2560x1441) and a new stage `ShExpGI` right after `Collect SSAO`, before `LightComposition`.
    `SetUniform shexpGi` (samples, radius, strength, march steps, `gfx.h kGiSteps`), then `SHEXP_GI` gathers into
    `ShExpGI` from the depth / normal / albedo G-buffers, the light buffer (`RGBA8_DepthAlias_Temp`: ambient + sun x
    shadow + lamps, SSAO applied) and last frame's `Emissive` target (the Emissive stage clears it only later in the
    frame): per pixel, hemisphere directions whose sample point lies behind the visible surface are blocked by that
    surface; if it is near (within 2 x radius), faces the pixel and (Normal / Strong) no closer surface lies between
    them along a short depth march, its albedo x light + emissive is gathered with a distance falloff, and the mean
    over the cosine-weighted directions is the bounce irradiance (first in-game check, run `20261119_011126`: the
    first version also weighted by both cosines, counting the receiver's twice, and with strengths 0.5 / 0.8 / 1.2
    the bounce was about 10x too faint to see, +0.11 brightness levels; retuned to this estimator and strengths
    1 / 2 / 3, checked in game: run `20261119_012538`). `SHEXP_GI_APPLY` (`states/voxel/add_rgb.state`, rgb only so the specular term in alpha stays)
    brings it to full resolution with a 4x4 depth- and normal-aware filter and adds strength x GI to the light buffer;
    `LightComposition` then multiplies it by the receiving surface's albedo like any other light;
  - bloom, `AlwaysOnTop` and `Overlays` (UI) still draw into the window at full resolution;
  - each anchor is checked. If one is missing (e.g. a mod changed the pipeline), that option is skipped and logged.
- **Live changes**: on the render thread between frames (`SwapBuffers` hook) the pipeline is rebuilt: `release()`
  (vtable 3), `_loaded = 0`, `load(original text)`. `release()` does not reset the base size (only `initDefault`
  does), so the render targets come back at the right size. The engine's stage on/off flags (`+0x60`) are saved and
  restored by name. 120 frames later the hook checks in Horde's resource map (Modules::resMan at 0x3965A78) that
  `stonehearth_expanded_post.material` and the `shaders/stonehearth_expanded/` shaders are loaded **and compiled**. If they are not, it goes back
  to the stock pipeline for the session and logs it, so a missing file or a driver that rejects our GLSL can never
  leave a black 3D view. (Horde keeps a shader "loaded" when its GLSL fails to compile; pre-beta review item 9. The
  hook therefore also looks at every shader combination of ours: ShaderResource +0x68 / +0x70, 0x130 bytes each, +0 =
  the GL program, 0 when compile or link failed; +0x88 = compiled; recognised by vtable slot 4 = load 0x12EB6E0.) A
  combination first compiled later than those 120 frames is not covered; our post shaders run every frame with
  fixed flags, so they are compiled in the first frame.
- **Frame limiter**: `SwapBuffers` in the engine's GDI32 import table. The cap waits before the swap on a
  high-resolution waitable timer and spins only the last ~0.6 ms. More than one frame late = no catch-up burst.
- **Title / loading screen cap** (`menu_fps`, default 60, 0 = off; user 2026-12-12, RC 3): the same wait, but only while
  the engine's own UI screen (Client+0x5FC, set by SetUIScreen 0x180238D90; names at 0x1823F30F8: 0 title, 1 game,
  2 loading, 3 mod sync) is not the game screen. The Client pointer comes from the UI request dispatcher (brand.h). The
  player's own lower limit wins; unknown screen or another engine build = no cap. Every screen change is logged with the
  frames and seconds of the screen before (`gfx: UI screen ...`). Check: tools\menu_fps_game_test.ps1 (60 vs 0 starts,
  load times compared). 2026-12-12 (runs 20261212_111851 / 112045 / 112238 / 112431, gfx_frames.tsv): title screen
  p50 16.67 ms / p95 16.8 ms with the cap (60 FPS) vs ~2,000 FPS without; the screen-change line's average (16-17 FPS)
  includes the ~8 s start-up stall that both modes have (max frame 8.0-8.2 s). Load not slower (server 18.07 vs 18.98 s).
- **Distant detail** (`lod0`: 0 = Game default, 1 = Full; a look change, so off by default; user 2026-12-12, RC 3): the
  game draws far voxel models at LOD 1 (simpler shapes). Horde's drawGeometry (0x12935D0) turns a pipeline stage's
  `forceLodLevel` -1 / -3 into two passes: LOD 0 on the slice up to 41 % of the view depth, LOD 1 from 39 %, with the
  lodLevels uniform (setter 0x12A1B90: +0x448 band far edge, +0x44C near edge, +0x450 width) telling the shaders where
  to fade; the albedo stages (DEFERRED_ALBEDO_LOD / BUILDING_ALBEDO_LOD) add a cross-fade pass. With Full, the hook
  (client_perf.h hk_draw_geo + hk_lod_levels) makes such a call ONE LOD 0 pass over the whole slice (lod -1 keeps its
  depth offset at +0x480/+0x484, reset after), skips the cross-fade pass and moves the band to 1e6 / 2e6 so every
  shader sees "LOD 0, in front of the band". Shadows (drawRenderables at LOD 1) and the forward DEPTH pass (LOD 0) are
  not touched. `gfx_lod0=0` in features.ini: neither hook installed and the Settings row hidden; `gfx_lod0=1` forces
  Full for scripted runs. 2026-12-12 (run 20261212_121241, 200 save, 2560x1440, two rounds each): only far models
  change (1.6 % of the pixels, all in the upper 40 % of the picture), no missing or black geometry; paused 170 -> 238 FPS,
  GPU 4.3 -> 3.1 ms per frame (one geometry pass instead of two plus the cross-fade); running at 1x the game is CPU-bound
  (96-98 FPS with Full, 74-105 without), GPU 3.7-4.5 -> 3.2 ms per frame; VRAM the same (939 / 973 MB).
- **Distance fog as one screen pass** (`gfx_fog_screen=1` in features.ini, on; no Settings row; RC 3, user 2026-12-12):
  the high-quality pipeline's `Fog` stage draws every opaque object with a FOG context a second time in the far part of
  the view (`DrawGeometry class="~Translucent" context="FOG" frustum_start="0.7"`: a scene query over the grid cells and
  one batch per object; pass_cull already skips what cannot change a pixel, 0.45 -> 0.17 ms per frame,
  docs\section_a_fps_load.md). gfx.h (fog_quad) turns that draw into one full-screen pass,
  shaders/stonehearth_expanded/fog_screen: the game's own formula (utilityLib/fog.glsl calcFogFac with the farPlane
  uniform), the same sky colour (SkyTemp at the same coordinates) and the same blend state, with the depth of each
  pixel's visible surface read from the G-buffer (colour buffer 0 .r = -viewPos.z; 0 = nothing drawn, no fog). One
  difference: buildings (building.material.json has no FOG context) now fade into the fog like the terrain beside them.
  The stage keeps its id, so AOC's LOD 0 mode, which switches the stock Fog stage off for its own pass, switches ours off
  with it (no double fog). The fallback renderer keeps the game's pass; a shader that does not compile falls back to the
  stock pipeline. Test-only gfx command key `q`: 0 = the game's pass, 1 = the screen pass, 2 = no distance fog.
  2026-12-12, 200 save, 2560x1440, paused, two rounds each (runs 20261212_124421, _125243, _125929 with Draw distance
  250): the game's pass, the screen pass and no distance fog at all (q2) give the same picture (0.001-0.004 % of the
  pixels differ, all in the bottom strip where two shots of the same mode differ too), so at the game's cameras the
  distance fog never shows: it starts at farPlane / sqrt 2 of the CAMERA's far plane (camera +0x330, the frustum slice
  code at 0x12A5420 lerps +0x32c near / +0x330 far), and the Draw distance setting cuts the terrain off well before it
  (at 250 the terrain just ends, with no fade, in all three modes). The screen pass could therefore not be compared
  where fog shows; its far plane is the same general uniform from the same camera as the game's pass (createShaderComb
  0x12905D0 looks up frameBufSize, nearPlane, farPlane, camProjMat ... once for every shader combination, ours included). Paused FPS, the
  paired rounds: 207.6 -> 210.3, 211.0 -> 211.2, 285.5 -> 288.0 (+0.1 to +1.3 %); GPU ms per frame the same; running
  at 1x too noisy to tell. Shader compiled, 8 pipeline reloads OK.
- **VSync**: the hook reads the game's own `renderer.enable_vsync` and sets `wglSwapIntervalEXT(0 / 1)` on the render
  thread when it changes, and logs what the driver reports back. The game's own `wglSwapIntervalEXT` calls (through
  the `wglGetProcAddress` import) are wrapped and logged. **Only once the player has changed the box**: OK saves a
  value that differs from the one the screen opened with (the game's own `oldConfig.enable_vsync`, read from
  `radiant:get_config_options` when the screen opens, stock and ACE; presets that move the box count) -> app.js
  writes `stonehearth_expanded_gfx.vsync_managed = 2`, kept from then on. The stock game never set the swap interval, so the
  driver's default applied (WGL default interval 1, i.e. VSync on, unless the driver panel decides). The stock box
  default is unticked (`stonehearth.json`), and applying that for everyone would switch VSync off, and the frame rate
  uncapped, for players who never touched the box. (Pre-beta review item 4: an older build wrote 1 on EVERY OK, so
  changing only the music volume turned a driver's VSync off for good. A saved 1 or `true` is now ignored: those
  players are back on the driver's VSync until they change the box.)
- **Particle / icon-size hooks on first use**: both sit on per-emitter / per-shader paths, so they are installed only
  when the option is first used (at start if saved, else from the render thread between frames; both functions run
  only on the render thread, so neither can be running at that moment).
- **Particles**: `CubemitterNode::update` (0x12DDCE0) calls `cubemitter_update_and_spawn(node, count)` (0x12E2AB0),
  which moves the live particles and spawns `count` new ones. The hook keeps each new particle with the chosen
  probability (100 / 50 / 25 / 0 %). Live particles are untouched, so effects fade out naturally and no emitter
  state is changed; mods' effects are covered too. Fewer particles = less CPU simulation and smaller instance
  uploads, not only less GPU work.
- **Settings**: user_settings.json `"stonehearth_expanded_gfx": { render_scale, fps_limit, particles, ao_quality, anim_mode, lod0, vsync_managed }` plus the
  game's own `renderer.enable_vsync`. The settings screen saves them with `radiant:set_config`. It also sends them
  straight to the hook as `GET /stonehearth/ui/stonehearth_expanded_hook/gfx/s<scale>_f<fps>_v<vsync>_p<particles>_a<ao>_m<anim>_l<lod0>`
  (brand.h dispatcher hook, same trick as the logo); the copy it sends at startup is marked `.../gfx/sync_s...`. The
  hook re-reads the file when it changes; a re-read without our block is ignored, so an engine rewrite of the file
  cannot switch options off. `gfx_scale` / `gfx_fps` / `gfx_vsync` / `gfx_particles` / `gfx_ao` in features.ini override both
  (scripted runs).
- **Benchmarks** (`SHEXP_NO_USER_SETTINGS=1`, set by bench_run and gfx_game_test): the hook does not read the file
  and ignores the UI's `sync_` copy, so a player's render scale / frame cap / particles / ambient occlusion / VSync never change a
  measured run. Only the `gfx_*` overrides and explicit commands (test scripts) apply.
- **gfx_diag=1** (default 0, set by gfx_game_test): frame statistics (`gfx_frames.tsv` every 10 s, a `gfx frames` line
  in hook.log every minute) and test screenshots (`gfx_shot.req`).
- **Test tools**: `hook\test\gfx_transform_test.cpp` (offline: pipeline rewrite on the real stock files, both
  pipelines). `hook\test\gfx_shader_test.cpp` (offline: compile + link like Horde, GPU time per pass with
  `GL_TIME_ELAPSED`, upscaler on a real screenshot). `tools\gfx_game_test.ps1` (in game: per configuration a
  screenshot read back from the real frame via `gfx_shot.req`, FPS / p99 from `gfx_frames.tsv` every 10 s, GPU busy %
  and dedicated VRAM from the Windows GPU counters, process CPU %; `-RunConfigs` for the unpaused runs with the
  client-thread sampler).
- **Client-thread sampler**: `native_prof_client=1` (needs `gfx=1`) points the native sampler at the render thread
  (the one that calls `SwapBuffers`) and writes `native_prof_client.tsv`.

## Results (2026-11-18, current build = main 561bfd1 + this branch, `ui_host=1` with main's ShUiHost)

100 save, 2560x1441, RTX 5070 Ti, 165 Hz display. Runs `20261118_191942` (all options), `20261118_192923`
(client-thread profile), `20261118_193541` (VSync read-back, 67 %, settings screen). GPU ms/frame = GPU busy % from the
Windows counters / FPS; VRAM = the game process's dedicated GPU memory (the UI host process is not included). "stock"
is this build with every graphics option off; a vanilla-game column was not measured for these (graphics options
change nothing in the simulation).

Paused (10 s per setting, same camera):

| Setting | FPS | p99 ms | GPU ms/frame | VRAM | game CPU |
|---|---|---|---|---|---|
| stock | 170.6 | 8.61 | 4.35 | 929 MB | 138 % |
| render scale 75 % | 170.9 | 8.42 | 3.06 | 830 MB | 137 % |
| render scale 67 % | 171.9 | 8.29 | 2.69 | 759 MB | 136 % |
| render scale 50 % | 170.4 | 8.29 | 2.14 | 612 MB | 137 % |
| particles reduced (50 %) | 171.2 | 8.13 | 4.34 | 943 MB | 137 % |
| particles off | 170.3 | 8.54 | 4.35 | 943 MB | 137 % |
| frame rate limit 60 | 60.0 | 16.85 | 4.38 | 943 MB | **80 %** |
| VSync box on | 171.2 | 8.32 | 4.35 | 943 MB | 135 % |

Running game (30 s per setting; a few FPS difference is within noise):

| Setting | FPS | p99 ms | GPU ms/frame | VRAM | game CPU |
|---|---|---|---|---|---|
| stock | 87.8 | 25.3 | 4.38 | 955 MB | 201 % |
| frame rate limit 60 | 59.7 | 25.7 | 4.57 | 952 MB | 183 % |
| render scale 75 % | 83.2 | 24.5 | 3.32 | 735 MB | 202 % |
| particles minimal (25 %) | 90.3 | 21.8 | 4.54 | 939 MB | 199 % |

- **Render scale** cuts GPU time per frame (-30 % at 75 %, -51 % at 50 %) and graphics memory (-100 to -320 MB).
  FPS does not change on this PC because the game is CPU-bound (the GPU is idle 25-60 % of the time); it helps
  players with a weaker GPU or less VRAM. Screenshots: `docs\img\upscale_compare.png` (100 / 75 / 50 %). The upscale
  pass itself costs 0.078 ms (offline timing).
- **Frame rate limit** works and saves CPU (paused: 138 % -> 80 % of a core at 60 FPS).
- **Particles**: no measurable FPS change; the particle code is at most ~2 % of the render thread (profile below).
- **VSync box**: the hook sets swap interval 1 and the call succeeds, but the NVIDIA driver on this PC reports
  interval 0 right after (`wglGetSwapIntervalEXT`), and the game keeps running at 171 FPS on a 165 Hz display. The
  driver's own settings override the application here (most likely "Vertical sync: Off" in the NVIDIA control
  panel), so no in-game VSync can work on this PC. On a driver that leaves it to the application, the box now works.
  The frame rate limit (e.g. 165) is the in-game alternative.
- **Settings screen**: the block shows 4 rows (3 sliders + the memory line), the memory line updates live (942 MB).
  (The memory line was removed later the same day; the block now has the 3 slider rows.)
  Fixed in this run: at the bottom of the scrolled tab the last row was behind the OK / Cancel bar
  (`docs\img\settings_spacer_fix.png`).
- Live switches: every pipeline rebuild OK, 24/24 stage states restored, our material + shader found 0.7 s later.

### Client / render thread profile (running game, no cap, ~86 FPS, 120 s, 82,733 samples)
Full output: `docs\gfx_client_profile.txt` (`tools\gfx_prof_diff.ps1`). Shares of all samples:

| Where | Share |
|---|---|
| no engine frame on the stack (the walk stops in code without unwind data: mostly the GPU driver) | 33.4 % |
| innermost frame in an unknown module (`other` = the GPU driver nvoglv64, not registered with the sampler) | 22.9 % |
| client main loop (engine frames present) | 66.5 % |
| - frame render (`client_chk_game_time_last_render` 0x231000) | 48.0 % |
| -- Horde renderer (HordeRenderer vfunc_22): render scene 21.1 %, draw geometry 20.3 % (renderables 10.3 %), scene grid query / culling 10.0 % | 26.1 % |
| -- animation update (skeletons, `get_bone_node`, animation offsets) | 13.4 % |
| -- Horde scene node updates | 12.5 % |
| - client Lua GC step loop (0xC74010: `lua_gc(STEP)` until the frame's deadline) | 9.7 % |
| - network / server message processing | 8.0 % |
| cubemitter (particles) update + spawn | <= 2.2 % |
| `RenderDevice::updateBufferData` (buffer uploads) | < 0.8 % (not in the top 250) |

What this means for the remaining roadmap items:
- **Fewer draw calls** (item 8) is the one worth doing: Horde's draw path (~20 %) plus driver time (up to ~1/3 of
  the thread) is where the render thread spends most of its time.
- **Cheaper buffer uploads** (item 9): the engine's own upload function is below 1 %; any gain would have to come
  from the driver side of uploads, which this profile cannot separate from draw-call cost. Low priority.
- **GPU particles**: particles are at most ~2 % of the render thread. Not worth it.
- Not graphics, but visible here: the client Lua GC (9.7 %) and the animation update (13.4 %).

### Known issues
1. **Task-marker icons grew and blurred below 100 % render scale** (the red banner icons in `upscale_compare.png`).
   Cause: the fixed-size screen elements (stock + ACE shaders `screenspace_fixedsize`, `world_space_ui`,
   `thought_bubble`, ACE `shooting_star`, the only shaders with this uniform) size themselves by `1 / viewPortSize`,
   and `Renderer::commitGeneralUniforms` (0x128D600) sets `viewPortSize` to the current viewport, i.e. the scaled
   render target. **Fix** (`gfx.h` `hk_commit`): a post-hook re-sends `viewPortSize` = window size through
   `RenderDevice::setShaderConst` (0x12526E0) when the current shader has that uniform and the viewport has the
   scaled size. The icons keep their on-screen size; they are still drawn at the render scale's resolution, so
   they are a little softer. **Checked in game** (run `20261118_203420`, hook.log `viewPortSize 1920x1080 -> window
   2560x1441`): `docs\img\icon_fix_compare.png` (top row before, bottom row with the fix, 100 / 75 / 50 %).
   Minor, not fixed: the selection outline (`utilityLib/outline.glsl`) uses `frameBufSize` for its pixel width,
   so it gets thicker at low render scale; `frameBufSize` must stay the target size for blur / SMAA / fog.
2. Graphics memory after switching render scale back to 100 %: checked over 4 switch cycles in run `20261118_203420`
   (game process, max over 10 s each): start 931 MB; at 100 % again 980 -> 1,040 -> 1,051 -> 1,040 MB; at 50 %
   614 / 559 / 625 MB. **Not a per-switch leak**: after the first switches the driver keeps about 110 MB it does not
   give back, then it stays flat. A player who changes the setting once pays this once; a restart returns it.
3. ~~Our memory line counted the game process only~~: removed (2026-11-18 ~22:10, `mods/stonehearth_expanded_settings` ships baked
   with video memory + RAM bars for game + UI host). The hook's PDH thread and `/gfx/stats` endpoint are gone too.
4. **Render scale / AO / GI did not apply to the high-quality pipeline on launches with `mh_early=1`** (found
   2026-11-20 by the UI chat's run `20261120_172640`; playtest.md note 11). Every launch that evening, including the
   user's play test `20261120_163158`, logged `gfx: WARNING the pipeline was loaded before the hook`.
   - Cause: with `mh_early=1` the injector loads the hook ~0.1 s after start. `init_thread` installs the mod hash hooks,
     then waits 3 s (`Sleep(3000)`, the injector's old delay) and installs the rest, so `gfx::install` ran ~5.6 s after
     start. The engine loads `forward_postprocess.pipeline.xml` ~5 s after start, earlier now that start-up is faster.
   - Effect: `hk_load` never saw that load, so the hook had no pipeline text and no resource. `reload_pipeline` had
     nothing to rebuild: the saved options were not applied at start, and settings changes did nothing for the
     high-quality pipeline. Only the low-quality `forward.pipeline`, loaded later on a fallback switch, got them.
   - Launches without `mh_early` installed gfx ~2.4 s after the hook loaded, before the pipeline (e.g. run
     `20261120_002524`: gfx 00:25:26.8, pipeline 00:25:31.5).
   - **Fix:** `gfx.h` part 1 (`install_pipeline`: settings + PipelineResource vtable slots 4 / 0) now runs first in
     `init_thread`, before mh_early's wait and before every other hook. The rest of gfx (`install`: timer,
     SwapBuffers / wglGetProcAddress, particles, icon size, settings screen) stays where it was.
   - The vtable swap is a data write and safe at any time; `hk_load` only needs `g_opt`. The resource-map walks
     return early while Horde's map does not exist yet.
   - hook.log now logs `gfx: pipeline load hook installed N ms after process start`. The WARNING stays for a hook
     that is still injected late.
   - Not done: recovering a pipeline that was already loaded. That would need the pipeline text again, and only the
     engine knows which mod's file won.
   - **Checked in game** (run `20261120_174758`, main d123b0c, mh_early=1, launched the way a player has it, no
     `SHEXP_NO_USER_SETTINGS`). Saved `stonehearth_expanded_gfx` used old steps: render scale 85, AO 1, GI 2. 200-save copy, paused,
     camera on the banner.
     - hook.log: `pipeline load hook installed 95 ms after process start`, with no WARNING. `start: ... ao_quality=2
       gi_quality=3` (the old steps read as Enhanced / On).
     - The first load of forward_postprocess (4.4 s after the pipeline hook went in) was already built with render
       scale 85 %, AO step 2 and GI step 3. Our material and 5 shaders loaded.
     - Every live change (GI off / on, AO off / on, stock, back) rebuilt the high-quality pipeline. The settings
       screen asked for the steps and got `Enhanced AO step 2, GI On step 3`.
     - Screenshots: start-up vs the same values set live later differ by 0.2–0.3 % of pixels, 0.01 % by more than 6
       levels: the paused scene's noise. So the start applied exactly what the settings screen applies.
     - GI off → on: 14.4 % of pixels change, 1.9 % by more than 6 levels, +0.38 levels mean. AO game default →
       Enhanced: 9.4 %, 2.8 %, +0.21. Stock (100 %, no AO / GI) → start: 19.5 %, 4.8 %, +0.59.
     - GPU ms per frame at 85 % (2560x1441 window): GI +0.41 (2.50 → 2.91), Enhanced AO vs the game's AO +0.21
       (2.74 → 2.95). Start 2.90 vs stock at 100 % 2.94: render scale 85 % pays for both.
     - The settings screen showed Ambient occlusion "Enhanced" and Global Illumination "On", two positions each.
     - The copy was deleted; the original save, `user_settings.json` and the archives were unchanged (hash-checked).
