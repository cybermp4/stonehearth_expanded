# Lights at night and GPU animation (user questions, 2026-11-19)

## 1. Are animations on the GPU?

**Skinning, yes; the pose, no.** The vertex deformation already runs on the GPU: each voxel vertex carries a bone index
and the shaders read the joint matrices as uniforms (`docs/re_geometry_cpu_copies.md`, `docs/graphics_options.md`). No
CPU skinning or morphing reads the vertex arrays. What stays on the CPU is the **pose**. The pose step 0xBC1630 does the
following for each animated entity:

- samples the animation's keyframes;
- looks up every bone node by name (`Skeleton::get_bone_node` 0xBC7E70, a string-keyed map);
- calls the node's `set_transform`, so Horde's scene update recomputes the bone transforms.

Since `anim_offscreen_skip` (`docs/client_perf_a9_a11.md`), the pose step runs only for entities a camera can see:

| View (run `20261119_120539`) | "update animation" per frame |
|---|---|
| Town | 0.9 ms |
| Close | 0.6 ms |
| Zoomed out | 2.2 ms |

Share of the remaining pose step (client sampler, run `100332`):

| Part | Share |
|---|---|
| Bone-name lookups | ~24 % |
| Engine set-transform wrapper (0x873920) | up to ~37 % |
| Keyframe sampling and the rest | the remainder |

A GPU path would mean putting the keyframes in a texture and having the vertex shader sample the pose. That would also
remove the visible entities' pose step. However, the bone nodes are real scene nodes: carried items, hats and bone
effects attach to them, so their CPU transforms are still needed. That is a large engine change for at most ~0.6–2 ms per
frame.

Cheaper and exact on the CPU:

- cache each controller's bone-node pointers instead of the name lookup per bone per pose;
- skip `set_transform` for a bone whose transform did not change.

Neither is built yet.

## 2. Lights

**How the engine draws them (decompile).** Each light pass calls the Horde light loop 0x1291C30, which works in two
stages.

Light selection (0x129C390):

- The lights come from a scene query on the camera frustum. Only enabled lights with radius r2 (LightNode +0x97C) ≠ 0
  are kept.
- Directional lights (sun or moon) come first. The point lights follow, sorted by screen coverage.
- The total is capped at EngineConfig +0x24 = `renderer.max_lights` (user setting 250; engine default 50).

Then, per light:

- frustum cull of its box;
- a shadow map, for at most `max_shadows` lights within 200 blocks, and only when shadows are on (off on the user's PC);
- the uniforms (`lightPos` +0x920, `lightRadii` = (+0x978, +0x97C, 1 / (r2 − r1)), colour);
- its screen rectangle;
- a draw callback.

The light pass appears twice in the high-quality pipeline (`forward_postprocess`):

| Stage | Pipeline command | Callback | What it draws per light |
|---|---|---|---|
| Light | `DoDeferredLightLoop` | 0x1286400 | Builds the context name from three to four std::string pieces (light context + pipeline name [+ `_INSIDE`]), switches material if the name changed, and draws a sphere of radius r2 + 1 into the light buffer. |
| Water | `DoForwardLightLoop` | 0x1286930 | Sets the scissor and redraws the water geometry in the light with its `_WATER` context. |

Details of the deferred light draw:

- `states/voxel/add.state`: depth test on, back faces culled.
- `_INSIDE` (the light covers the whole screen): no depth test, front faces culled.
- Per pixel, `deferred_no_shadow_omni_lighting.shader` reads two RGBA32F G-buffers (depth and normal), rebuilds the
  position, applies `_calcOmniAttenuation` (0 from r2 on) and Blinn-Phong, and blends additively into the RGBA32F
  light buffer. That is about 64 bytes of memory traffic per lit pixel per light.

**Measurement: `light_probe=1`** (features.ini, measurement only) and `tools\light_probe_test.ps1`. On a copy of the 200
save, the test sets the clock to 22:15, runs 60 s so the lamps switch on, pauses, and points the camera at the town
hearth. Then, in a close view and a zoomed-out view, it steps `max_lights` through 250 / 120 / 60 / 30 / 15. Per step,
`light_probe.tsv` records:

- lights considered, selected and drawn, and how many were `_INSIDE`;
- their summed screen area and mean radius;
- CPU ms of the deferred loop and of the light selection;
- GPU ms, from timer queries, of the deferred light pass, the water light pass and the whole 3D pipeline.

`tools\light_probe_report.ps1` summarises the run.

**Candidate: `light_depth_bounds=1`** (exact). For each point light, `GL_EXT_depth_bounds_test` keeps only the pixels
whose stored scene depth lies inside the window-depth range of the drawn sphere. A rejected pixel's surface is farther
than r2 + 1 from the light, and the shader adds exactly 0 there because colour and specular are both multiplied by the
attenuation. So the picture cannot change, and the pass skips the shader on surfaces seen through the sphere but behind
it, or, for `_INSIDE` lights, in front of it. Offline check (`client_perf_test`, test 6): 8,000 spheres around a
perspective and an orthographic camera, 4.46 M points the light reaches, 0 outside the bounds. The test run switches it
off / on / off at `max_lights` 250 and takes screenshots for a pixel comparison.

**Results** (run `20261119_181537`, merged build from main, 200-save copy, clock 22:15 → paused at 23:53, the user's
`max_lights` 250, shadows off). Each phase is the average of about 8–10 one-second rows. `close_ml15`, `far_ml15` and
`close_db_off_again` are taken from their clean rows only, because the old script labelled the next step's set-up rows
with the previous phase (fixed: the script now ends each step with `phase=after_…`).

| View, max_lights | fps | Lights drawn | Deferred loop CPU ms | Deferred pass GPU ms | Water loop CPU ms | Water pass GPU ms | 3D pipeline GPU ms |
|---|---|---|---|---|---|---|---|
| close, 250 (= 120 / 60 / 30) | 197 | 29 | 0.095 | 0.334 | 0.164 | 0.023 | 3.73 |
| close, 15 | 200 | 15 | 0.061 | 0.328 | 0.089 | 0.022 | — |
| far, 250 | 113 | 250 (of 302) | 0.687 | 0.310 | 1.551 | 0.762 | 5.80 |
| far, 120 | 131 | 120 | 0.373 | 0.295 | 0.754 | 0.234 | 4.88 |
| far, 60 | 140 | 60 | 0.216 | 0.269 | 0.412 | 0.107 | 4.61 |
| far, 30 | 147 | 30 | 0.138 | 0.229 | 0.239 | 0.015 | 4.45 |
| far, 15 | 148.5 | 15 | 0.100 | 0.200 | 0.146 | — | — |

Light selection (0x129C390, both loops together): 0.01 ms close, 0.09 ms far.

What the numbers say:

- **The GPU cost of the lights is small and does not depend on `max_lights`.** The deferred pass is ~0.3 ms with 29 or
  with 250 lights: it is fill-bound, and the lights' total screen area stays around 4 screens (many small spheres far
  out, or a few large ones close).
- **The cost is per light on the render thread, zoomed out.** From 30 to 250 lights, the frame grows by 2.05 ms (147 →
  113 fps), while the GPU pipeline (5.8 ms) stays well under the frame time (8.9 ms). The render thread's light loops
  account for it: the water loop's CPU grows by 1.31 ms (6 µs per light) and the deferred loop's by 0.55 ms (2.5 µs per
  light). The water pass's GPU time also grows, by 0.75 ms, but that overlaps with the CPU work.
- **Close views are not affected.** Only 29 lights are near the hearth, so any `max_lights` ≥ 30 gives the same frame.

**Depth bounds (`light_depth_bounds`):** exact. Off vs on differed by 24 pixels, the same as off vs off again (16–56
pixels: animated particles of the paused scene). But there is no gain: the deferred pass went 0.334 → 0.328 ms close, and
0.31 → 0.59 ms (slower) zoomed out. Dropped; the switch stays off.

**What the water loop does per light (decompile).** 0x1286930 sets the scissor to the light's rectangle and calls
drawGeometry 0x12935D0 with the context "light context + `_WATER`". That runs a full scene-grid query on the camera
frustum (0x1294070 → 0x1274F50) and draws every water renderable in view. Per light: one scene query plus all the water
draws, clipped by the scissor.

What those draws add:

- `materials/water.material.json`: `OMNI_LIGHTING_NO_SHADOW_WATER` = `states/voxel/add_offset.state` (Add, no depth
  write); `DIRECTIONAL_LIGHTING_WATER` = `water.state` (Replace, depth write). Both use `shaders/water_lighting.shader`.
  No mod overrides the material. ACE's copy of the shader is the same apart from GLSL 410 syntax.
- The shader lights water by `length(lightAmbientColor)` only: rgb = colour × |ambient| × (N·L × 0.5 + 0.5), alpha = 1.
- `lightAmbientColor` is LightNode +0x994 (uniform setup 0x128E470). None of the 129 `*.animatedlight.json` files in the
  installed mods sets an ambient colour. `Light::set_ambient_color` is only used on the sky's and the portrait's
  directional lights.
- The target is `RGBA8_Water_Temp` (RGBA8). The sun or moon light comes first in the loop and draws full screen with
  Replace, writing alpha 1 on every water fragment.

So a point light adds rgb +0, which is exact in UNORM, and alpha +1 on fragments that already hold 1, which clamps. Those
fragments always hold 1: same shader, geometry, polygon offset and depth test, and the directional pass writes depth, so a
fragment that passes for the point light passed for it too. Every point light's water draw leaves the buffer unchanged.

**Optimizations, ranked:**

1. **`light_water_skip=1`** (exact; built, off by default). It drops only the drawGeometry call inside the forward
   callback, for a light with ambient (0,0,0), in a `WATER` loop, after a full-screen directional light. The callback
   still runs (scissor set and reset), and so do the loop's per-light uniforms.
   - Lights with an ambient colour draw as stock. So do points before the sun or moon, and the other forward loops
     (`forward.pipeline`, portrait).
   - `light_water_verify=1` draws one skippable light every 16th loop anyway. It reads the light's rectangle (+4 px) of
     the bound target with `glReadPixels` before and after, and counts any changed pixel.
   - Offline (`client_perf_test`, test 8): 10 loop cases (suffix SSO / heap / other, directional first or not, rectangle
     full or not, ambient 0 / −0 / set, switch off). Every callback runs; only the expected drawGeometry calls are
     dropped.
   - Expected zoomed out with 250 lights: most of the water loop's 1.55 ms CPU (its per-light uniforms remain, ~0.5 ms)
     plus its 0.76 ms GPU, about 113 → ~130 fps. Close views gain ~0.1 ms.
   - **In game: passes** (run `20261120_002524`, merged build from main, 200-save copy at night, `max_lights` 250;
     phases off → on → verify → off again, ~8–9 one-second rows each):

     | View | fps off / on / off again | Water loop CPU ms off → on | Water pass GPU ms off → on | Draws skipped per frame |
     |---|---|---|---|---|
     | close | 191.8 / 196.9 / 190.1 (+3 %) | 0.168 → 0.039 | 0.025 → 0.006 | 28 of 29 |
     | far | 109.9 / 129.7 / 107.8 (+19 %) | 1.558 → 0.237 | 0.729 → 0.003 | 249 of 250 |

     - Exact: `light_water_verify` drew and compared 174 (close) + 134 (far) skippable draws, and **0 changed the water
       buffer**; 0 could not be checked.
     - Screenshots: off vs on differ by 96 / 128 pixels (close / far), off vs off again by 128 / 88. Both are the
       animated particles of the paused scene, so there is no difference beyond that noise.
     - The one point per frame that still draws is the sun / moon pass (directional, needed).
     - The per-light uniforms left in the water loop cost less than guessed: 0.24 ms at 250 lights (~1 µs per light).
     - Not explained: the 3D pipeline's GPU timer rose by ~0.3–0.5 ms elsewhere in the frame with the skip on. Close it
       went 3.38 → 3.88 ms; far it fell 5.84 → 5.40 ms, less than the 0.73 ms the water pass saved. The skip only removes
       draws and the picture is the same, so this is probably the GPU clocking down at lower load (not checked). The
       fps rose in both views.
   - Recommended: default on (`light_water_skip=1`); `light_water_verify` stays a test switch.
2. **The deferred loop's CPU** (2.5 µs per light: the context string built from 3–4 std::string pieces, the material
   check, the per-light uniform list with its std::string keys). Caching the context string per (light context, inside)
   is exact and would save part of the 0.69 ms at 250 lights. Not built yet; smaller.
3. **`max_lights`** is visual-only: fewer of the smallest far lights. With (1), 250 lights cost much less zoomed out, so
   there is no need to lower the user's setting.
4. Not worth it: depth bounds (above), and a 16-bit light buffer instead of RGBA32F (the pass is only 0.3 ms GPU).

### Max Lights slider up to 400 (user request, 2026-11-20; 350 since 1.1.2, user 2026-12-15)

**Engine: safe above 250 (decompile).**
- The config reader (the `renderer.*` reader in the decompile's `_global_006.c`: `renderer.max_lights` →
  EngineConfig +0x24) and the user-settings reader (`max_lights`) store the number as it is, with no clamp.
- The light selection 0x129C390 puts the directional lights in uncapped. It collects the point lights into two
  growable `std::vector`s, sorts them, and copies them in until the list holds `max_lights`. It only compares counts;
  there is no fixed-size array.
- The loop 0x1291C30 walks that vector.
- Shadowed point lights have their own cap (EngineConfig +0x28) and a 200-unit distance limit. Lights past that cap
  are drawn without a shadow, so a larger `max_lights` adds no shadow maps.
- The probe's `light_ctl max_lights=` writes the same field. It accepts values up to 100000.

**UI** (`patches/smod/stonehearth/ui/root/js/app.js`, `_shexpBrand`, only while our hook is loaded, like Max Citizens
150):
- The stock and ACE settings views both re-create `#maxLightsSlider` with `max: 250` each time the graphics config
  arrives (`_updateGfxTabPage`). The reopen raises the max to 400 right after that (never lowers a bigger max).
- jQuery UI 1.10.3 keeps `options.value` untrimmed and trims only when reading. So a saved 251–400 is shown and saved
  again as it is; without the patch, a saved 300 would be read back and saved as 250.
- The default and the presets (all ≤ 250) are unchanged; the user's 250 stays 250 until they move the slider.
- Offline check: the real reopen block, cut out of app.js and run in Chromium with the game's jQuery 2.1.4,
  jQuery UI 1.10.3 and Ember 1.8.1, passed 15 of 15 checks. They cover saved 250 / 400 / 300 twice / 1, preset 120,
  trimming at 400, a max of 500 kept, and Max Citizens still 150. The whole app.js parses.

**Cost:** it only matters where more than 250 lights are in view. The far view of the 200 save has 302.
- Estimate first (from run `20261119_181537`): +52 × (2.5 µs deferred + ~2 µs water-loop uniforms) ≈ +0.23 ms zoomed
  out with `light_water_skip=1`, and +0.45 ms CPU plus ~0.18 ms water GPU without it.
- Measured (run `20261120_002524`, water skip off, set at run time through `light_ctl`):

  | View | fps at 250 / 400 | Lights drawn | Deferred loop CPU ms | Water loop CPU ms | Water pass GPU ms | 3D pipeline GPU ms |
  |---|---|---|---|---|---|---|
  | close | 192.0 / 193.3 | 29 / 29 | 0.097 / 0.096 | 0.167 / 0.166 | 0.026 / 0.025 | 3.41 / 3.40 |
  | far | 109.4 / 102.2 (−7 %) | 250 / 302 | 0.693 / 0.822 | 1.562 / 1.892 | 0.743 / 1.465 | 5.86 / 6.53 |

  - Without the skip, the 52 extra lights cost +0.64 ms per frame. Most of it is the water pass: its GPU time doubles,
    far more per light than from 120 to 250 lights (why is not known; it doesn't matter with the skip on).
  - The deferred pass's GPU time stays ~0.32 ms.
- **With `light_water_skip=1` (derived from the same run):**
  - The water loop's growth goes away: ~1 µs per light left, so +0.05 ms, and its GPU time is ~0.
  - What remains is the deferred loop's +0.13 ms.
  - So 400 costs ~+0.18 ms zoomed out: about 129.7 → ~127 fps (−2 %), against −7 % without the skip.
- A town with more lamps in view scales linearly: about 0.5 ms more per 150 extra lights with the skip.
- No crash, error or log line at 400. The probe set the engine field directly; the settings slider writes the same
  value through `user_settings.json`.

## 3. Animation setting: CPU / CPU multi-threaded / GPU (design, 2026-11-19)

The user's decision: "Animation" becomes a graphics setting like the others, with the default CPU = stock.

**The per-frame path today (decompile).**

1. The pose step 0xBC1630 calls MoveNodes 0x742D70 with (animation resource, time, skeleton scale, a
   `std::function<void(const std::string&, const Transform&)>`).
2. MoveNodes (0x741510) works out the frame pair at 30 fps: f and f + 1, with fraction t. For each bone listed in the
   animation (names as C strings at +0x30), it:
   - builds a std::string of the name;
   - reads both frames' 10 floats (position × skeleton scale, quaternion, scale);
   - interpolates them in doubles (csg::Transform);
   - calls the function.
3. The function (0xBC1360):
   - converts the transform to a matrix (0x15529B0);
   - applies the controller's optional per-bone offset (+0x100 / +0x158);
   - finds the joint node by name (`Skeleton::get_bone_node`, an unordered_map keyed by string);
   - calls the joint's `set_transform` (RenderNode vtable +0xA8, then 0x873920, then Horde).
4. Horde's scene update recomputes each joint's model-relative matrix and copies it into its VoxelModel's skinning
   arrays (joint nodes are type 0x11, direct children of the model, index at +0x1A8; 0x1308F20 writes the rows).
5. Each voxel mesh draw passes the model's matrices as `uniform mat4 bones[50]`. The vertex shader picks one per vertex
   (`vertCommon.glsl`, `DRAW_SKINNED`: `boneIndex` attribute, rigid skinning, no weights).

**Costs left after `anim_offscreen_skip`** (run `20261119_120539`):

| View | "update animation" per frame | Pose step's share of the client thread |
|---|---|---|
| Town | 0.9 ms | 7 % |
| Close | 0.6 ms | 2.4 % |
| Zoomed out | 2.2 ms | 13 % |

Horde's `update_nodes` stays at 13–15 % in every view, so moving bones are not its main cost.

### Option A: CPU multi-threaded (exact, pixel-identical)

- **On worker threads:** steps 2–3 without the `set_transform`: MoveNodes, run with our own `std::function` (a minimal
  MSVC `_Func_impl`: `_Do_call` and `_Delete_this`), then for each bone the engine's own matrix conversion, the offset
  and the bone-node lookup. The engine's math is unchanged, so the matrices are bit-identical.
- **Thread safety:**
  - MoveNodes' profiler scope ("ani move nodes", 0x7A6C10) is thread-local: off, a no-op, on threads that never
    enabled it.
  - Its strings use the CRT heap, which is thread-safe.
  - The skeleton's name map and the animation data are only read.
  - The engine's CachingAllocator is not used on this path (to be confirmed by the probe below).
- **On the render thread:** the recorded `set_transform` calls in the original order, then Horde as before.
- **Batching:** poses due in a frame are queued during the frame callbacks and run in one parallel batch before the
  first `Renderer::render` of the frame (before Horde's scene update). Lifetime check: a queued controller whose entity
  went away during the frame must be dropped. Plan: probe first how often controllers die mid-frame.
- **Workers:** the same budget as the "CPU cores used" policy (`docs/multithreading_design.md`): off below 6 cores,
  workers = setting − 2.
- **Expected gain:** the parallel part is the sampling, strings, lookups and math, roughly 60 % of the pose step. On a
  6-core CPU that saves about 0.3–0.4 ms per frame in town and about 1 ms zoomed out.

### Option B: GPU (visually equivalent, not pixel-identical)

- **What moves:** steps 2–5 for posed bones.
  - All clips go into one RGBA32F texture: per frame and bone, 3 texels (position, quaternion, scale).
  - The skinned vertex shaders compute `bones[idx]` themselves from (clip base, f, f + 1, t, scale, joint → track
    map). The data comes in through the existing `bones` uniform: the matrix slots become a header and map, so the
    engine needs no new uniform plumbing.
  - The texture is bound to a fixed unit; a `glUseProgram` wrapper (gfx.h already hooks `wglGetProcAddress`) sets the
    sampler uniform once per program.
- **What stays on the CPU:**
  - the joints that have attachments: carried items, hats and effects hang on `ATTITEM*` / `ATTOVERCOG` bones;
  - the model's bounding box (bind pose + margin for culling);
  - every model the shader path can't handle.
- **GL needs:** vertex texture fetch, available on every GL 3.x GPU (`GL_MAX_VERTEX_TEXTURE_IMAGE_UNITS > 0`). It
  works with GLSL 1.20 (`texture2DLod`) and the 4.00 variants. Fallback: CPU (stock), chosen per model, and globally
  when the feature or a shader compile is missing.
- **Result:** the GPU interpolates in float while the engine uses doubles, so positions differ around 1e-6 blocks.
  Visually the same; pixel diffs only where an edge lands exactly on a pixel centre.
- **Work:**
  - every skinned shader and pass: G-buffer attributes / albedo, shadows, portrait, selection outline, depth, water
    lighting, … and ACE's shader overrides, if any touch `vertCommon`;
  - clip upload and the joint → track maps;
  - attachments and mods with custom rigs.
  - Clearly the largest of the options: several days plus in-game checks of every animated kind.
- **Expected gain:** nearly all of the pose step, about 0.8 ms per frame in town and about 2 ms zoomed out. That is
  +10–18 % FPS in those views, minus a little vertex work.

### Order

1. **Probe** (measurement): split the pose step's time (MoveNodes vs `set_transform`), count controllers that die
   mid-frame, and verify that our own `std::function` reproduces the engine's per-bone matrices bit for bit.
2. **Option A**, behind `anim_mode=1` + settings entry, off by default.
3. **Option B** after A, behind `anim_mode=2`, with a per-kind visual check.

### Option A built: `anim_mode` (2026-11-19; run in game, see the results below)

`hook/src/client_perf.h`; `features.ini` `anim_mode=0` (default: nothing installed), `1` = forced on, `-1` = the
settings screen decides. The row "Animation (character poses)" offers CPU (game default) / CPU multi-threaded. It is
shown with gfx=1 only when the hook reports `anim=1` in its availability reply (hooks installed and 6+ physical cores).

**Hooks:**

| Hook | Role |
|---|---|
| "update animation" 0xBC1200 | Keeps the entity alive (shared_ptr via 0xBB4AD0, released after the batch). When `client_probe` hooked this site first, the hook chains behind its timing. |
| Pose step 0xBC1630 | Queues an eligible pose; the `std::function` argument is moved with `_Move` + `_Delete_this(false)`, or the heap pointer is taken. |
| `Slot<FrameStartInfo>::Signal` 0x23B160 | After the "render frame start" signal returns: runs the batch, replays, releases the entities. |
| `RenderNode::set_transform` 0x873920 | Recorded per job on threads that run a queued pose. |
| Bone creation 0xBC7780 | Tripwire. On a worker it runs under a lock and turns the mode off for the session. |

**Rules:**

- A controller is eligible once a render-thread pose of its current (skeleton, bone count, animation resource) created
  no bone.
- Batches of fewer than 8 poses run inline.
- The render thread works on the batch too.
- With `anim_offscreen_skip`, the skip test comes first, and the entity's node is noted at replay.

**Verify mode `anim_mt_verify=1`:** every 50th queued pose is posed again on the render thread, recorded only. Its calls
must equal the worker's: same count, same nodes, bit-identical matrices.

**Per-minute log line:** poses on workers / inline / on the render thread, calls replayed, batch ms per frame, and any
bone creations on a worker.

**Offline (`client_perf_test`, test 7):**

- `std::function` move, both the in-place and the heap target;
- shared_ptr release;
- 200 frames of 0–299 fake pose steps, each setting 5–41 bone matrices, posed by 4 workers in 195 batches plus inline
  ones. The 639,250 replayed `set_transform` calls are identical to a stock run's calls, in the same order.

**In game** (run `20261119_182337`, merged build from main, 200-save copy, `anim_offscreen_skip=1, anim_mode=1,
anim_mt_verify=1`, compared with `20261119_120539` = `anim_offscreen_skip=1` alone; client_probe_test town / close /
far):

- **Verify:** 0 mismatches all run (about 120,000 queued poses posed again on the render thread). 0 bone creations on a
  worker. 4 pose workers (8 physical cores allowed).
- **Frame rate** (`gfx_frames.tsv`, 10 s trimmed at both ends):

  | Phase | fps without | fps with anim_mode=1 | Change |
  |---|---|---|---|
  | town | 119.3 | 123.0 | +3 % |
  | close | 124.9 | 135.6 | +9 % |
  | far, before the drop | 77.3 | 83.0 | +7 % |

- In this run's far phase, the last 40 s fell to 54 fps. Its far phase ran 60 s later in game time than the earlier
  run's, because the town phase was longer. That fits dusk lamps switching on (§2: lights cost the most zoomed out), but
  the light probe was off in this run, so it is unverified.
- **Render thread:** "update animation" went 0.91 → 0.39 ms per frame in town and 2.20 → 0.54 ms far. The batch adds
  0.1–0.5 ms in town and close views and 0.9–1.0 ms far: the parallel pose (the render thread's own share is ~25 %) and
  the in-order `set_transform` replay (~3,800 calls per frame in town), which stays on the render thread.

**GPU option estimate (for the user):** with A in place, the render thread's remaining animation work is the replay and
its share of the pose, about 0.1–0.7 ms per frame. That is the most a GPU pose could still remove (≤ 3–5 % fps), and the
CPU fallbacks below (blends, head turning, carried items, effects, picking) keep part of it on the CPU. Recommendation:
park B, and offer CPU / CPU multi-threaded in the settings row.

### Option B refined by the decompile (2026-11-19, research only)

**Facts:**

- `bones[i]` = joint i's transform relative to the model, copied from `joint+0x08` (Horde `_relTrans`) into
  `model+0x1F0` by `VoxelModelNode` onPostUpdate (vtable +0x78, 0x130C6F0).
- There is no inverse bind: the bind offset is baked into the vertices when meshes are built (0xBFE780). Vertex stride
  0x2C, `boneIndex` a float at +0x0C.
- Every non-instanced voxel mesh is drawn with `DRAW_SKINNED`. Static objects use the instanced path, which binds no
  bones and is never skinned.
- Animation resource layout:

  | Offset | Contents |
  |---|---|
  | +8 | bone count |
  | +0xC | frames |
  | +0x10 | fps 30 |
  | +0x14 | data offset |
  | +0x30 | bone names in track order |

  Per frame and bone, 10 floats: position xyz, quaternion **w x y z**, scale xyz. MoveNodes lerps the floor and ceil
  frames (rotation via 0x1552A50).
- Tracks and joints are matched by name every pose. The joint index is the bone's creation order in that Skeleton
  (name → index at Skeleton +0x48). A per-model track → joint map is needed, and it can grow. Nothing caps it at the
  shader's 50.
- **ACE overrides every Horde shader**, `vertCommon.glsl` included (only `attribute` → `in` plus its own `#version 410`).
  So the GPU code cannot live in our copy of `vertCommon.glsl`: it would have to be spliced into the source at
  `glShaderSource` (gfx.h already hooks `wglGetProcAddress`), where the stock and ACE texts both contain
  `uniform mat4 bones[`.

**Cases a GPU path must leave to the CPU (per controller, each frame):**

1. A blend between two animations (controller +0xB0 / +0xFC: lerp from the previous pose).
2. Per-bone offsets (+0x100 / +0x158: `rotate_bones_to_face`, head turning toward a target).
3. Anything attached to a joint: carried items and hats are child nodes of joints and need its CPU transform.
4. Effects placed at a bone (they read the bone node's world transform).

Also, mouse picking (ray cast 0x1309B50, `joint+0x48`) and the model's culling box use the joints' CPU transforms. With
frozen joints they would follow the bind or last CPU pose: picking off by a few voxels on moving limbs, unless the joints
are still posed every few frames.

**Consequence:** hearthlings often carry items, turn their heads and switch animations, so a large share of the visible
poses would stay on the CPU. The GPU path then saves less than the whole pose step (estimate: well under the 0.8 ms in
town / 2 ms zoomed out). Building it means the shader splice, an animation texture, the per-model parameter block in
`bones[]`, and the fallbacks above. A probe can count how many visible poses would qualify (no blend, no offsets, no
joint children) before any of that is built.

`anim_gpu_probe` (built, measurement only) is that probe. Its ride-along on the water-skip launch (`20261120_002524`)
measured nothing: main's `features.ini` has `anim_mode=0`, so the pose hook it counts in is not installed, and it logs
nothing then. A later launch needs `-Extra 'anim_gpu_probe=1,anim_mode=-1,anim_offscreen_skip=1'`: the pose hook, plus
the setTransform hooks for the joint check. `anim_offscreen_skip` changes only what is off screen. Not urgent: B is
parked.
