# Render probe for 1.1 item 24 (render FPS in big towns vs AOC)

Branch `render-probe-1-1` (2026-12-03). Measurement only: both switches are off by default (`hook\features.ini`,
`packaging\features.player.ini`; the payload check treats them as dev-only), and nothing that is drawn or simulated
changes. Code: `hook\src\render_probe.h`, statistics `hook\src\frame_stats_core.h` (offline test
`hook\test\build_frame_stats_test.cmd`, 25 checks + 6 mutants). Background: the item 24 study (side-session note
`item24_render_fps.md`, sections 1, 4, 5) and `docs\re_client_frame.md`.

## What each switch logs

### `frame_clock=1`

The engine's `SwapBuffers` import (GDI32 IAT) wrapped by a stopwatch, nothing else: no pipeline, particle, icon or
settings hook (unlike `gfx` / `gfx_diag`, which need `gfx=1`). So it can run in `bench_run -Vanilla`: the base game
finally gets an FPS number. Frame time = the interval between `SwapBuffers` returns, the same definition as
`gfx_diag` (with `gfx=1` the stopwatch wraps gfx's hook, so the limiter wait is inside the frame as in `gfx_frames.tsv`).

- `frame_clock.tsv`, one row per 10 s: `t_s, label, frames, secs, fps, mean_ms, p50_ms, p95_ms, p99_ms, max_ms,
  low1_fps, low01_fps, frames_over_33ms, frames_over_50ms, swap_call_ms_per_frame` (time inside the `SwapBuffers` call:
  driver present / GPU wait; with `gfx` also its limiter wait).
- `summary.txt`: `fc_run_*` (every frame since the first one, load screen included) and, once a window was asked for,
  `fc_win_*` + `render_probe_window running|done <s>`.
- hook.log: one `frame_clock:` line a minute.
- Definitions (as `gfx_diag`): percentile = the value at rank floor(q * n) of the sorted frame times; "1 % low" =
  1000 / mean of the slowest max(1, n / 100) frames; "0.1 % low" the same with n / 1000. The run / window keys come from
  a 0.01 ms histogram (exact frames above 250 ms), within 0.005 ms of the exact values.

### `client_phases=1`

A hook on the engine's phase marker `0x7A6F00` (every client / render phase starts with `marker(name)`; prologue checked
byte for byte like every other hook site: if the 16 bytes differ, hook.log says `client_phases: STANDS DOWN` and nothing
else of client_phases is installed). On the client thread (the first caller of "rendering frame") each phase lasts from
its marker to the next marker. A frame = from one "rendering frame" marker to the next, so the phase rows add up to
the frame time. Phases seen in the code: rendering frame, render load res, render fire traces, show stats (debug only),
render, render finalize, render ce, render swap, send msgs, browser queue (includes the client Lua `update` and the
Windows message loop: the update has its own counter, not this marker), dispatching input, fire traces, update cursor,
plus the UI copies (system ui buffer copy to pbo, unmap ui pbo, copy ui pbo to ui texture). Marker calls on other
threads (CEF's paint thread) are only counted.

Nested timings (inside a marker phase, also reported as their own rows; `parent` = the marker phase of their last call):

| row | what | normally inside |
|---|---|---|
| `lua_gc` | the client Lua GC loop `0xC74010` (lua_gc STEP until its deadline). With `phases=1` timed through the existing `hk_phase<PH_GC>` hook, else its own hook | send msgs |
| `fow_render` | the fog-of-war render `0x888610` (ortho camera over the explored map into FogOfWarRT) + the batches it draws | render |
| `swap_buffers` | the `SwapBuffers` call | render swap |

Draw calls: the engine's own Horde batch counter (StatManager at `0x3965A68`, +4 = stat 0x65 "Batches", +0 =
triangles), reset by the engine right before "render load res" every frame; read at "render load res" and at "render
swap" (difference = this frame's batches). A plain memory read; no GL call is hooked.

Output:
- `client_phases.tsv`, per second, one row per phase: `t_s, label, phase, parent, frames, calls_per_frame,
  ms_per_frame, p50_ms, p99_ms, max_ms, share_pct` (share = of the frame row's ms; the `frame` row is the whole frame).
- `client_frames.tsv`, per second: `frames, fps, frame_ms, p50 / p99 / max ms, low1_fps, longest_ms,
  longest_phase (+ ms)` (the biggest marker phase of the slowest frame), `batches_per_frame, batches_p99,
  tris_k_per_frame, fow_batches_per_frame, gc_deadline_left_ms` (time left on the GC's deadline when it starts),
  `gc_over_ms_per_frame` (how far past its deadline the GC ended), `gc_frames_over, other_thread_marks`.
- `summary.txt`: `cp_run_*` / `cp_win_*`: frames, frame_ms, `cp_*_phase(<name>)  ms_per_frame  share_%  calls_per_frame`,
  batches / tris / fow batches per frame, GC deadline / overrun.
- hook.log: the five biggest phases once a minute.

### `msgs_probe=1` (with `client_phases=1`; branch `fow-skip-1-1`)

The split of `send msgs` asked for by the probe check (`docs\probe_check_20261203.md`: the per-second worst frames and
most 1 % lows are `process msgs` bursts). `process msgs` `0x264FB0` applies the server's object stream; it and the
functions it calls open the engine's scoped profiler zones (begin `0x7A6C10(scope, name)`, end `0x7A6CC0(scope)`; a
no-op unless a thread turned its profiler on, but always called). Hooked: begin, end and the LuaObject -> Lua table
rebuild `0x7C8460`. Only the client thread is looked at, and only while the `process msgs` zone (its name literal) is
open; zones are paired by the scope object's address (`hook\src\msgs_zone_core.h`: an outer end drops inner entries
that never ended, counted; offline test `hook\test\build_msgs_zone_test.cmd`, 57 checks + 11 mutants).

Rows (nested, like `lua_gc`; `parent` = the enclosing zone, or the marker phase for `msg:process msgs`):

| row | what |
|---|---|
| `msg:process msgs` | the whole receive-and-apply step (normally inside `send msgs`) |
| `msg:process read queue` | the message handler `0x22BEC0` (its own 50 ms deadline) |
| `msg:update object` | one call per object updated (calls_per_frame = objects updated per frame) |
| `msg:end update` | `0x21B6E0`: the buffered trace flush (client Lua traces, renderers, UI trace router) |
| `msg:lua_table_rebuild` | outermost `0x7C8460` calls: one per DataStore whose whole Lua table is rebuilt |
| `msg:<other zone>` | any other zone opened inside (up to 16 named rows, then `msg:(other)`) |

Before installing, the three hooked prologues, the begin / end / rebuild thunks, the prologues of `0x264FB0`,
`0x23E6B0`, `0x21B6E0` (not `0x22BEC0`: net_probe may hook it) and, in all four functions, the `lea rdx, <zone name>`
+ call of the begin thunk + the name text are checked; any difference: hook.log `msgs_probe: STANDS DOWN`.

Output (on top of client_phases'):
- `client_phases.tsv`: the `msg:*` rows per second (`max_ms` = that second's worst frame of the zone).
- `summary.txt` / `render_probe_window.txt`: `cp_*_phase(msg:...)` as every phase; per msg row
  `cp_*_msg_worst(<zone>)  max_ms  sec_p50_ms  sec_p90_ms  seconds  max_calls_in_a_frame` (the distribution of the
  per-second worst frame over the run / window); `cp_*_msg_objects_updated_per_frame` and
  `cp_*_msg_datastores_rebuilt_per_frame` (mean, most in one frame); `cp_msgs_probe, cp_msgs_unpaired_zones,
  cp_msgs_stack_overflow, cp_msgs_stray_ends` (pairing health; all near 0 expected).
- hook.log: one `msgs_probe:` line a minute (each zone's ms per frame, worst frame, calls per frame).

### `render_probe.req` (run folder, read once a second, then deleted)

- `label=NAME`: the following tsv rows carry NAME (`tools\client_probe_test.ps1` writes `town` / `close` / `far` and
  `-` between views).
- `window=N`: start an N-second window; when it ends, `render_probe_window.txt` gets the window's `fc_win_*` /
  `cp_win_*` keys (summary.txt keeps them too). `stop` ends a running window early.
- `tools\bench_run.ps1 -FrameClock` sets `frame_clock=1` (also with `-Vanilla`), writes `window=<MeasureSeconds>` at the
  start of its measure window and copies `render_probe_window.txt` into `bench.txt` (not into the results columns;
  `RENDER_WINDOW_MISSING` in the note if the window file never came). `-Set client_phases=1` does the same for the phase
  keys. The `-Vanilla` swaps and restores are unchanged.

## Run plan (from the study, section 5)

Same 200-save copy, ACE on, 2560x1441, uncapped (the NVIDIA driver here forces VSync off), speed 1, same game hour;
views from `client_probe_test.ps1` (town at the banner, zoomed close, zoomed far; 90 s each) plus 60 s paused at the
banner; 2 launches per set (run-to-run spread on this PC ~10 %); daytime + one night variant.

| Set | Build | Shadows | How |
|---|---|---|---|
| A | base game | off / Ultra | `bench_run -Vanilla -FrameClock` (the save's own camera; frame_clock only) |
| B | Expanded player set + probes | off / Ultra | `client_probe_test.ps1 -Extra frame_clock=1,client_phases=1` (views + labels) and `bench_run -FrameClock -Set client_phases=1` |
| C | base game + AOC 0.97.9 defaults | off / Ultra (AOC shadows) | AOC copy as in `other_with_expanded_test.ps1`, `frame_clock` only (AOC is never patched by us) |
| D | Expanded + AOC | Ultra | `frame_clock` only |
| E | B + each candidate switch (C1-C5) as it is built | Ultra | as B |

Shadows: `user_settings.json` renderer `enable_shadows` / `shadow_quality` (the dev copy has shadows off); restore it
after each set. A views driver for the base game (gfx=0) does not exist yet: set A / C use the save's camera, or
`client_probe_test.ps1` gets a `-Vanilla` mode later (it forces `gfx=1` today).

## Go criteria (study section 5)

- **Go** for a candidate when all hold:
  - its phase / row costs >= 1 ms per frame or >= 8 % of the frame in the town view with shadows Ultra;
  - its fix gains >= 5 % average FPS or >= 10 % 1 % low, in both launches, beyond the ~10 % run-to-run spread;
  - the picture is identical (`gfx_shot` pixel diff no larger than off vs off).
- **Visual changes** (fewer cascades, LOD 0 everywhere, AOC-style shadows): only as a Settings choice, off by default,
  after the user has seen screenshots.
- **No-go**: anything that pauses, hides or stops simulating entities; any gain under 3 %; the GC candidate (C5) if
  `lua_gc` only fills spare time (`gc_over_ms_per_frame` ~0 and frame time unchanged when it is shorter).
- **Item done** when the B vs C gap with shadows Ultra is explained phase by phase and every exact candidate above the
  go line is built and benchmarked once at the section end.

## To check in the first game launch

- hook.log: `hooked engine phase marker (client_phases)`, `hooked fog-of-war render`, `client_phases: client thread
  <tid>`, `frame_clock: SwapBuffers IAT stopwatch ON`; no `REFUSED` / `STANDS DOWN`.
- `frame_clock.tsv` fps / p99 / 1 % low agree with `gfx_frames.tsv` (`gfx_diag=1` in the same run) within noise.
- `client_phases.tsv`: the marker rows add up to the `frame` row (share ~100 %); the `frame` row's fps matches
  frame_clock; `render` and `browser queue` hold most of the time; `lua_gc` > 0 in game; `fow_render` calls every few
  frames; `batches_per_frame` in the thousands in a big town (AOC's figure: ~7,000 on their town), 0 / -1 means the
  StatManager read is wrong.
- base game (`-Vanilla -FrameClock`): only the SwapBuffers line in hook.log for render hooks, the restore runs as before.
