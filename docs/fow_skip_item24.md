# Fog-of-war render skip for 1.1 item 24 (`fow_probe` / `fow_skip`)

Branch `fow-skip-1-1` (2026-12-03). Background: `docs\probe_check_20261203.md` (render frame: the fog-of-war render is
2.17 ms of a 17.3 ms frame, 222 batches) and the follow-up study (side note `refchurn_render_study.md`, section B): the
fog of war is redrawn every frame without a change check. Code: `hook\src\fow_skip.h`; decision, verify compare and
statistics: `hook\src\fow_track_core.h` (offline test `hook\test\build_fow_track_test.cmd`, 73 checks + 17 mutants).

## Switches (both off by default; `hook\features.ini`, `packaging\features.player.ini`)

| switch | what it does |
|---|---|
| `fow_probe=1` | measurement only: tracks every input of the fog-of-war render and counts the frames in which none changed. Always renders. Dev-only (payload check: `_probe`). |
| `fow_skip=1` | on such a frame the render is not run: `FogOfWarRT` keeps the previous picture. A real render at least every 120 FoW frames (safety net). |
| `fow_skip=2` | verify: such frames render anyway; the RT is read back before and after the render and the frames whose pixels differ are counted. Players never get 2 (payload check). |

`fow_skip` stays 0 in both files until the coordinator's in-game verify passes (below).

## The render and its inputs

The engine's fog-of-war render (HordeRenderer, once per frame on the render thread) points its orthographic camera at
the explored map, then calls `h3dRender(camera, fow pipeline)`: clear, a HEIGHT pass over scene 0 (terrain, trees,
buildings, construction height maps; walking citizens have no HEIGHT material) and the FOW_RT_EXPLORED pass (the
explored-region cubes). Only that one call is redirected (a call-site patch; everything around it, including the
camera setup and the uniforms computed from the camera afterwards, runs as stock). Per FoW frame, before deciding:

1. the lazy node updates the render's own scene query would run are flushed first (same order, same work);
2. the camera and target state is compared byte for byte with the state of the last real render: camera abs matrix,
   viewport + ortho planes + output block, output texture; camera / pipeline handles, renderer resolution, RT size and
   RT parameter. Occlusion culling on for the FoW camera = always render (its results depend on earlier frames);
3. every change signal since the last decision is a reason bit (any thread; a signal from another thread is also
   counted as `other_thread`).

| reason | set by |
|---|---|
| `init` | no real render yet, or the contexts / scenes the FoW pipeline draws not seen yet (learned in the first real render: the draw hook records context ids and scenes) |
| `camera`, `target` | the byte compare above (an unreadable camera also counts as `camera`) |
| `node` | a node of a drawn scene entering / leaving / changing in a render queue: scene-graph node update (every updated node, after its transform: flag and transform changes mark the subtree dirty), queue change (old and new key material), supernode key change, voxel-mesh queue removal, scene-graph add / remove. It counts when its material (node material, queue key material, the old key material) has a drawn context, or when it is a skinned model (VoxelModelNode with joints) above such a mesh. A material whose context list is not built yet, an unreadable node, more than 256 nodes / 4 levels below a skinned model = counts |
| `explored` | the explored-region setter (any call) and `h3dUnmapNodeParamV` on a drawn node |
| `uniform` | the global uniform setter with a name the stock FoW shaders declare (`viewProjMat`, `viewMat`, `worldMat`, `worldNormalMat`, `modelScale`, `bones`, `cubeBatchTransformArray`, `cubeBatchColorArray`, `global_desaturate_multiplier`), float values compared by value, any other type = change; light, sky, fog and `fowViewMat` globals are not read by those shaders |
| `resource` | `h3dLoadResource` / `h3dUnloadResource` of geometry, material, code, shader, pipeline, voxel / instance geometry, shader state (unknown type = counts) |
| `resize`, `option` | `h3dResizePipelineBuffers`; `EngineConfig::setOption` when the config bytes change |
| `occlusion`, `refresh` | see above; refresh only in skip mode |

A frame is "unchanged" when no bit is set. Every hook site (14 prologues, 16 bytes each), the three called helpers, the
call sequence around the patched call, the h3dRender thunk and the VoxelModelNode vtable are checked before anything is
installed; any difference: hook.log `fow: STANDS DOWN (...)` and the fog of war renders as stock.

Known limits (covered by verify and the 120-frame refresh, not by tracking): a `modelScale` / per-node uniform change
without a dirty mark; mod shaders in the HEIGHT pass that read other globals; a modded fow pipeline. Ancestors of
HEIGHT nodes reached by dirty propagation can set `node` without a visible change (costs skips, not correctness).

## Verify (`fow_skip=2`)

On an unchanged frame: read the FoW framebuffer (bound during the FoW draw; GL_SAMPLES must be 0) as RGBA float with
`glReadPixels` (read / pack state saved and restored, pack buffer unbound, old GL errors drained first), run the real
render, read again, compare bit-exactly (`compare_rgba`: differing pixels, their box, max |diff|). A failed read counts
as `verify_read_fail`, never as a match. The first 10 mismatches go to hook.log with pixel count, box and frames since
the last change. Changed frames are plain renders and are not compared.

## Outputs

- `fow.tsv`, one row per 10 s: `t_s, label, mode, frames, rendered, skipped, unchanged_pct, r_<reason>` x 12,
  `render_ms_per_render, decide_us_per_frame, update_us_per_frame, verified, verify_differ, verify_read_fail,
  verify_max_px, node_events_per_frame, node_checked_per_frame, node_relevant_per_frame, skin_scans_per_frame`.
- `summary.txt`: `fow_mode, fow_active, fow_refresh_frames, fow_contexts`; `fow_run_*` (and `fow_win_*` for the
  render_probe.req window): frames, rendered, skipped, unchanged_pct, reason(name), render_ms_per_render /
  per_frame, decide_us / update_us per frame, verify keys in mode 2; event counters (`fow_node_events`,
  `fow_node_relevant`, `fow_unreadable_nodes`, `fow_other_thread_events`, `fow_other_thread_renders`,
  `fow_explored_setter_calls`, `fow_uniform_sets`, `fow_resource_events`, `fow_option_events`), `fow_rt`,
  `fow_node_types_flagged`.
- hook.log: install line, the drawn contexts once known, one `fow probe|skip|verify` line a minute (+ `fow verify:`).

## Caveat: what a skip saves

`update_us_per_frame` is work the render would do anyway (moved, not added). Some of the 2.17 ms may also reappear in
the main render: buffer uploads or state changes the FoW pass did first are then paid by the next pass that needs them.
So the gain is the `client_phases` frame time / `frame_clock` fps difference, not `render_ms_per_render` x skipped.

## In-game check (coordinator)

1. `fow_probe=1` (+ `client_phases=1`): unchanged % with a still camera and while panning, the reasons that block skips.
2. `fow_skip=2`, a still camera for a few minutes, then panning / zooming / building / mining: `fow_run_verify_differ`
   must be 0 (and `verify_read_fail` 0), hook.log without `MISMATCH`.
3. `fow_skip=1` vs the existing benchmark (`frame_clock`): fps / frame time with a still camera; look at the fog edge
   while exploring and building.
