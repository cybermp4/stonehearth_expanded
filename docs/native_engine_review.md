# Native engine review (2026-11-21)

The user asked to extend the overhaul to native C++ engine work, building on what exists, and to judge it by simulation
speed and population scaling. Read-only review of `docs\`, `native\features.ini`, the hook, the side worktrees and the
shared notes. Each point is tagged **V** (verified: measured, with its run, or seen in code, the decompile or a log) or
**H** (hypothesis: inferred, not measured). The engine is x64 `stonehearthd.dll` of 1.1.0.949 (stamp 0x5C33BC76).

Sources for the developers' statements: Stonehearth forum, "DT: Performance" (topic 36344), Radiant dev max99x,
26 June / 1 July 2018, before 1.0. No numbers in the thread.

## Where we stand (V, `runs\bench_results.tsv`, 15 min at 1x)

| Save | Base game t/s | Base server ms/tick | Ours t/s | Ours server ms/tick |
|---|---|---|---|---|
| 100 hearthlings | 15.31 (20261117_093108) | 63.0 | 19.46 (segval_100) | 41.9 |
| 200 hearthlings | 12.71 (20261117_100809) | 77.3 | 19.10 (segval_200) | 47.5 |
| 200, 4x | 12.48 at 3x (034555) | 77.9 | 16.34 (seg4x_200) | 56.6 |

- The game ticks at most 20 times per second (one tick per 50 ms deadline), so at 1x both saves are close to the cap.
  What is left to win is **headroom**: the 200 save already uses 47.5 of 50 ms per tick.
- H: from the two points (+5.6 ms per tick per 100 hearthlings), a town of about 250-300 would fall under 20 t/s again.
  We have no save that big; extrapolation only.
- Memory growth, V: base ~90 / ~134 MB/min, ours ~23 / ~32 MB/min (100 / 200 save); ~9-12 MB/min after warm-up
  on the 60-min run 20261118_212315.

## 1. Native systems already found, measured or changed (V unless marked)

All are in-memory detours in `stonehearth_expanded.dll`, each with its own `native\features.ini` switch.
- **Memory:** Lua slab allocator + private heap (about -530 MB), trace registry, display-object cache drop
  (about -550 MB), navgrid subspace leak, A* shrink, segment heap (exe manifest, -226 to -386 MB). Together about
  -1.1 GB at 480 s. Rejected: mimalloc, JSON cache eviction, generational GC (archived).
- **Pathfinding / jobs:** the exact A* bundle (-32 % µs per expansion, 0 mismatches), `cube_round_fix`
  (+4.7 % t/s), `dst_share` (destination regions 14.8 -> 2.9 % of the server thread), `topo_wake_fix` (topology
  14.71 -> 0.30 ms/tick on the base 200 save), `job_deadline_guard` + budget trim (18.0 -> 18.93 t/s), `door_frc`
  (door Lua calls 5,028 -> 41 per tick), `region_iter_fix`.
- **Lua runtime:** our own Lua 5.1.5 DLL. GC atomic phase 192 / 237 -> 54 / 69 ms vs the base game (100 / 200).
  Registry cards; `fast_ref`, `lua_noarg`, `pcall_reuse`, `event_copy_fix`. The luabind boundary is profiled
  (per-object machinery ~4.8 % self); the luabind-dispatch chat is working on it.
- **Physics:** 4 sensor switches, 4.56 -> 2.58 ms/tick (base 6.28).
- **UI <-> game:** `json_fix` (stuck UI race), `ui_event_coalesce` (a queue that grew +1.6 GB in 4 min),
  `tr_fix` + trace.js, and the UI in its own process (`ui_host`: game -174 MB, 18.36 vs 17.0-17.6 t/s).
- **Rendering:** terrain recolour, water lights, VBO / clone leaks, multi-threaded posing (a settings choice),
  off-screen animation skip (opt-in).
- **Save / load / start-up:** async save (-0.71 s of a 3.7-4.0 s freeze), load 126 -> 42 s, the start-up stall fix.

## 2. The developers' 2018 bottlenecks in today's engine

| Claim (2018) | Still in 1.1.0.949? | Measured | Done | Left |
|---|---|---|---|---|
| (a) timers / alarms in Lua, move to C++ | Partly. A native TimeTracker exists; Lua timers (calendar, set_realtime_timer) still run in time_tracker_controller.lua (V) | Lua timer wheel 0.52 / 1.0 ms/tick at 1x / 4x; native real-time timers 1.1-1.4 ms/tick, mostly AI threads woken from sleep_realtime(0) (V) | Correctness only (clock wrap, stock timer bugs) | A native port of the Lua wheel: at most ~1-1.6 of ~47 ms/tick (H). Small. |
| (b) one AI coroutine per entity | Yes: one Coco fiber per AI component (V) | AI thinking >= 14.5 % of the server thread, event dispatch 15.2 %, the C++ AI framework ~1 % self (V); fiber switch cost unmeasured (H: small) | ai_rp, pcall_reuse, lua_noarg, aifix | Decompile-survey items 0.03-0.1 ms/tick each; the cost is the Lua work in the threads, not the switching (H) |
| (c) effect system: indirection, strings | Yes (V: animation lookup takes the resource lock and resolves aliases) | effect_tracks.lua 0.17 / 0.40 ms/tick (V) | GPU / particle leaks, posing | Small on the server; a client-side lead only |
| (d) JSON over HTTP, a bad JSON library | Yes (V): HTTP + long poll, every event deep-copies its JSON node, every response parsed and re-written (~15 GB short-lived heap per 20 min) | 13.6k trace updates/min, ~5 % of a core on CEF 156 (V) | json_fix, event coalescing, trace fixes, UI process | Skipping the JSON round trip (survey #6, not built); client-thread UI cost never ranked |
| (e) strings everywhere, low-level systems in Lua | Yes (V): path canonicalisation ~1.9 % + resource lock 3.4 % + string table 1.86 % | The Lua interpreter itself is only 2.1 % of the server thread (V) | canon_memo (load time) | So porting Lua to C++ pays only where it removes luabind calls or garbage (H); the lua-to-native chat |
| (f) reachability changes are expensive | Was O(N^2) per wake (V) | 14.71 -> 0.30 ms/tick with topo_wake_fix (V) | Fixed | Cancelled searches are 19.7 % of A* job time: AI behaviour, the wasted-searches chat |
| (g) navigation graph = most non-Lua CPU | Partly: navgrid code is 63.7 % of A* time, A* 27.5 % of the server thread (V) | Graph queries, not graph upkeep; no upkeep number (H) | The A* bundle | Upkeep not measured |
| (h) non-deterministic simulation | Yes (V): real-time job deadlines, hash-order listeners, no tie-breaks | ±4-5 % t/s run to run (V) | Our method: exact-verify modes, 15-min runs, base column | - |

## 3. Profiling the server thread

- **We have (V):**
  - per-tick phase and job timers in `runs\bench_results.tsv`;
  - the hook's `native_prof` sampler (~1 kHz, suspends the server thread, unwinds with our own unwind tables,
    names from the Ghidra export via `re_symbols.tsv`);
  - a Lua line sampler;
  - ETW stacks mapped through the Ghidra index.
- **Blind spots (V):**
  - ETW loses 84 % of stacks inside Coco fibers;
  - mode-4 "self" includes the Lua DLL below it;
  - client-thread phases are not timed;
  - no hardware counters.
- **Missing:**
  - a PDB (or WPA symbol file) built from `re_symbols.tsv`;
  - a fiber-aware stack walk in the sampler;
  - client-thread phase timers;
  - a 300-hearthling save for the scaling curve.

## 4. Native worker threads

- **The engine's threads (V):** the server thread runs the game loop, a second thread runs client and render, and the
  UI runs in its own process. There is one Lua state per side, the Lua 5.1 GC is not thread-safe, and the AI runs on
  fibers on the server thread.
- **Parallel A* was built and tried (V):**
  - v7 is exact, with 0 mismatches;
  - 100 save: 19.13 vs 19.29 t/s without workers;
  - 200 save: 17.81 vs 18.0;
  - 4x: -6 % t/s.
- **Why parallel A* didn't pay:** the job phase runs to a real-time deadline, so the time freed turned into +20-25 %
  more searches and more Lua, not more ticks. It's off.
- **Already on other threads:** async save, animation posing, the UI host.
- **Left:** the sensor scan, at most ~1.5-2.5 ms/tick (H); nothing pays at 1x without a bigger job-budget trim (H).

## 5. Hooking and binary patching

- **Hooking is required for any engine C++ change** (H: there is no engine source and no PDB), and it is already in
  place (V):
  - inline detours check 16 prologue bytes and suspend the other threads while patching;
  - the hook refuses any other engine build;
  - the Lua binary hooks install only on the original Lua DLL;
  - early injection.
- **The exe on disk:** the only change is the segment-heap manifest edit, made from a hash-checked stock exe.
  `segheap.ps1 -Restore` puts the stock exe back, hash-checked. No other exe change is planned; engine changes stay
  in memory.
- **Baseline (V):** 15-min runs at 1x on the 100 / 200 saves, with a base-game column (093108 / 100809).
- **Rollback (V):**
  - every fix is a switch (`=0`);
  - `bench_run -Vanilla`: original Lua DLL and smods, our mods parked, every fix 0;
  - `playtest.ps1 -Baseline` / `-NoSegHeap` / `-Cleanup`;
  - `baseline\manifest_sha256.csv` lists 1,282 binaries equal to Steam's.

## Doc contradictions found (to fix)

- `features.ini` comments say "not yet run in game" for `astar_ro`, `astar_parallel` and `anim_mode`; all three were
  run.
- `roadmap.md:43-50` still says "built, not yet run", while `roadmap.md:29-35` calls them verified defaults.
- `engine_leaks.md:219` says `tr_fix` is "not yet tested", but it's on and verified.
- Three docs say `region_iter_fix` is off; it has been on since 2026-11-20.
- A* share: `roadmap.md:108` says ~45 % (ACE perf monitor), the native profile 27.5 %.
- `roadmap.md:100` says "24 %" wasted searches; it was corrected to 19.7 % cancelled.

## Results since this review (2026-11-21)

- **Lua -> native ports (lua-native chat, run 20261121_083036, 200 save):** the first exact port (`ln_scp`,
  PathFinderComponent:set_current_path) ran 209,312 calls with 0 mismatches but was slower native than in Lua. Its
  real cost is ~0.06 ms/tick; the 0.65 ms the sampler charged it was native work done before the callback. The probe's
  top exclusive costs (ms/tick at 1x): set_now 1.41 (fired timers' callbacks), item_search _call_found_cb 0.64,
  find_path_to_entity 0.56 (A* set-up), events.listen 0.49, events.trigger 0.47. **Verdict (V):** no exact port of a
  Lua function pays, because the cost is the engine / luabind calls an exact port must keep. `ln_*` stay off.
- **luabind dispatch cache** (`lbd_cache`, off): merged after a review blocker (snapshot-thread use-after-free) was
  fixed and independently verified; census run pending, go / no-go threshold >= 0.5 ms/tick (docs\luabind_dispatch.md).
- **Wasted searches** (docs\wasted_searches.md): cancels are 16 % of A* work on the 200 save, a third of it from
  ACE's 5 s fabricate-chunk failsafe; exact reuse of finished searches is not worth building.
- **LuaJIT** (branch `luajit`, separate by user decision): loads and plays the 200 save after two engine-compatibility
  fixes (check_sandbox's error text; the engine reads PUC Lua's table layout at 0x180C5E210). **Timing verdict (V, 15 min,
  sampler=0):** 200 save 18.51 t/s / 49.73 ms per tick (run 20261121_171856) vs main 19.10 / 47.53; 100 save 18.93 / 43.6
  (173525) vs 19.46 / 41.89; JIT off 18.45 / 49.78 (175153), so the JIT gains nothing in game; lua_update +1.1-1.8 ms per
  tick, more >= 100 ms Lua updates (161 vs 123, 92 vs 36). Memory -0.45 to -0.54 GB private. About 3 % slower: not worth
  switching (docs\luajit_feasibility.md on branch luajit).
