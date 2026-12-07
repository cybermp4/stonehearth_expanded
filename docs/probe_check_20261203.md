# Probe check run 2026-12-03 (items 23/26, 24, pi_filter verify)

Run `runs\20261203_144114` (ace22_load_check, main 0b8068b, ACE 0.9.6.22c, copy of the 200 save, 4x, 900 s, player set +
`filter_req_comp=2, lb_census=1, native_prof=2, ln_probe=1, frame_clock=1, client_phases=1, gfx_diag=1`). Not a timing
run (lb_census costs 4.1 ms/t on its own; 16.13 t/s). All hooks applied, nothing stood down, 0 script errors.

## pi_filter (filter_req_comp + ACE PATCH 76): verify PASS
- 5,474,177 calls the hook would answer natively (entity without the component) checked against Lua: **0 disagreed**,
  0 errors; 2,256 calls ran Lua (entity has the component); 188 listed filter objects.
- = ~365 Lua filter calls per tick skipped with `filter_req_comp=1` (the default). Gain measured by a plain on run
  (pifilter_on_200_4x) against run c 20261203_141257.

## luabind boundary census (server Lua thread, per tick, 15,004 ticks)
| family | per tick | top entries (per tick) |
|---|---|---|
| luabind objects created / finalized | 9,045 / 8,959 | Entity 2,629, Point3 1,653, AIContext 880, CompoundAction 857, Mob 500, EventHandle 438, EntityState 345 |
| luaL_ref / luaL_unref | **78,633 / 78,475** | engine callers 0x1E3099 21.5k, 0x1E3007 14.6k, 0x1EE06E 12.3k, 0x1E30CC 8.3k |
| class __index lookups | 19,429 | Entity 10,409, Point3 1,597, AIContext 935, Mob 901, NonPersistentTimer 704 |
| lua_cpcall | 1,877 | caller 0x10322D7 1,358 (ExecutionFrame ProtectedCall), 0xFEEFC5 519 (event dispatcher) |
| dispatch_operator | 1,315 | __eq Entity 454, __eq Point3 303, __add Point3 143, __sub Point3 136, __tostring Entity 105 |

Native profile (mode 2, same run; 1 % of samples ~0.65 ms/t): dispatch_operator 0x10DA030 incl 1.95 %, destroy_instance
0x10D9F00 incl 3.07 %, push_new_instance 0x10DAA70 1.31 %, get_instance_value 0x10DA2C0 1.71 %. (0x10CB860 self 7.8 % is
the Lua action method dispatcher: the AI Lua below it, not overhead.)

Decisions (docs\lb_census_item23.md rules):
- **lua_cpcall closure reuse: GO, small.** 1,877/tick > 1,000; E ~0.28 ms/t plus ~1,900 fewer closures per tick of garbage.
- **`==` fast path for engine classes: GO.** 757 Entity/Point3 `__eq` per tick of 1,315 operators (~1.2 ms/t incl,
  census cost included); E ~0.3-0.4 ms/t; exact only if the class's `__eq` is checked to be the engine's own each time.
- **Registry ref churn: NOT worth as its own project** (follow-up study, side note refchurn_render_study.md). ~157k
  luaL_ref + luaL_unref per tick come from Radiant's luabind `handle` {L, ref, thread_ref}: built from the stack
  0x1E3060, copy ctor 0x1E2FC0, copy-assign 0x1EE020, dtor 0x1EC2F0 (+ inlined dtors in the LuaObject encoder 0x7C5E50
  and the Entity:get_component wrapper); driven by the per-tick LuaObject encoder that streams dirty DataStores and by
  get_component (3.4k calls/tick). Real cost without the census ~1.9 % of the server thread = ~1.2 ms/t (the 3-5 ms/t
  first guess was wrong: this run's share is inflated by the census itself). Levers: a native LuaObject encoder (exact,
  ~0.5-0.6 ms/t guess, high effort); get_component's Lua-component path (maybe, split first); one-call handle functions
  (marginal, 0.1-0.3 ms/t); dropping thread refs is not exact; the registry free list is already hot.
- Object births 9k/tick (2.6k Entity wrappers: a new userdata per push) feed the GC atomic walk (item 21). Reusing
  wrappers would change userdata identity (rawequal) - a behaviour change, not exact; noted only.

## Render frame (item 24; client thread, shadows off, 1920-class window, 900 s window)
- frame_clock 57.85 fps (p50 14.3 ms, p99 49.1 ms, 1 % low 15.9 fps); gfx_diag over the same window 58.0 fps: agree.
- Per frame 17.3 ms: `render` 7.9 ms (46 %), `rendering frame` 4.1 (24 %), **`send msgs` 3.8 (22 %)**, render swap 0.7,
  load res 0.3, browser queue 0.24; nested: **fog-of-war render 2.17 ms (12.5 %, 222 batches)**, client Lua GC 1.29 ms
  (7.4 %; over its 1 ms deadline in 99.6 % of frames, by 0.29 ms), SwapBuffers 0.16 ms.
- **9,252 draw batches and 9.7 M triangles per frame.**
- Follow-up study (side note refchurn_render_study.md):
  - `send msgs` runs to the next frame's "browser queue" marker: the client Lua GC (1.29 ms) + `process msgs` 0x264FB0
    (applying the server's object stream, 50 ms deadline, whole-table Lua rebuilds per changed DataStore). Median ~1.3 ms
    (the GC); the cost is bursts (per-second worst frame median 21 ms, p90 43 ms) and they make most 1 % lows. Scales
    with the server's change rate x speed. Next: a split probe of its zones.
  - Fog of war redraws every frame without a change check; inputs = quantised camera footprint, HEIGHT-pass geometry
    (terrain, trees, buildings; walking citizens have no HEIGHT pass) and explored cubes. An exact skip is possible if
    change tracking is complete: up to ~2.2 ms/frame (~+14 % fps) with a still camera, ~0 while panning. Probe first.
  - Client GC overrun 0.29 ms/frame = step granularity; not worth alone. Long single GC calls (per-second worst median
    5.9 ms, p90 18 ms; client atomic 5-20 ms every ~3 s) are: a "client GC pacing" switch after a per-phase probe.
  - 9,252 batches: G-buffer + LOD cross-fade band, the Fog stage redraws far opaque geometry; no cheap exact batching win.

## pi_filter plain on runs (200 save, 4x, 900 s, player set + astar_log=2; main 9ee3cba / 824b64c)
| run | filter_req_comp | ticks/s | Lua update ms/t | jobs ms/t | spatial cache ms/t | A* paths solved | monster A* / failed chases |
|---|---|---|---|---|---|---|---|
| c 20261203_141257 | 0 (before the merge) | 16.14 | 27.06 | 18.80 | 1.30 | 109 445 | 1.9 s / 167 |
| off 20261203_151642 | 0 | 16.11 | 27.10 | 18.89 | 1.25 | 106 519 | 1.0 s / 55 |
| on 20261203_145927 | 1 | 15.94 | 27.66 | 18.00 | **1.08** | 84 158 | **8.8 s / 5 382** |
| on2 20261203_153407 | 1 | 16.01 | 28.02 | 18.01 | **1.12** | 102 343 | 4.8 s / 652 |
Verdict: **keep on** (exact: 5.47 M verify checks, 0 disagreed). Its direct saving is the spatial-cache time, -0.13 to
-0.22 ms/t in both on runs (smaller than the 405-town estimate: one cache per hearthling here). The path and Lua-update
differences follow the runs' random fights (both on runs had more monster combat; the first an unreachable chase with
5 382 failed searches), not the filter, whose skipped Lua calls are side-effect free. The update sampler was off, so the
Lua-update difference is not attributed per function. Side find for items 18/29: one fight produced 5 382 failed
"chase entity" searches (8.8 s of A* on monsters) - a failed-chase back-off candidate.
