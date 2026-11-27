# Multithreading the simulation's native jobs — findings and design (draft, 2026-11-16)

Status: reverse engineering in progress. Each claim is tagged **CONFIRMED** (seen in decompiled code/binary), **STRONG**, or **HYPOTHESIS**. Measurements come from `docs/phase1_engine_architecture.md` §15–16.

**2026-11-18: the current design is "Design v7" at the end of this file** (read-only worker searches on the section-1 caches,
writes migrate to the main thread). Everything before it is the history of Stages A/B (v1–v6) and stays as the record.

## Why
At 105 hearthlings, native jobs take **47% of the simulation thread** (4× the share at 34), and the tick slips to 18.3/s (§16). At 34 hearthlings they took only 12%, so this target only became worthwhile at scale.

## How jobs run today [CONFIRMED]
- Each frame the server runs `FUN_18077b4b0` "processing job list" after the game tick, until the frame deadline (`sim+0x1308`, 50 ms).
- Job tree: a top-level **`FairTaskScheduler`** (`fair_task_scheduler.cpp`) round-robins between per-entity **`EntityJobScheduler`**s. Each of those is itself a `Tasklet` plus a **`PriorityScheduler`** (`priority_task_scheduler.cpp`) of that entity's jobs.
- **`Tasklet`** base (vtable `0x1C42488`, 5 slots). Layout: `+0x08` Simulation, `+0x10` owning scheduler, `+0x18` id (global counter, registered in a global id map), `+0x1c` slot (`-1` = none), `+0x20` name (`std::string`), `+0x40` status (`SetStatus` = `FUN_180b319f0`, names from the table at `PTR_s_active_182400090`; `GetStatus` = `FUN_180b313b0`), `+0x48`/`+0x4c` budget and counter (written by the base `Work`, `FUN_180b31e90`). `GetPriority` = `FUN_180b31380` (float), `GetId` = `FUN_180b313a0`.
- **Work is virtual slot 2 (`vtable+0x10`)**: `task->Work(int budget, bool flag)`, called from `PriorityScheduler` run-one `FUN_180ba1730` (asserts `!IsIdle()`).
- Job types: `AStarPathFinder` (vtable `0x1C434E8`, 8 slots), `BfsPathFinder`, `DirectPathFinder`, `ItemFinder`, `ItemFilterFinder`, `ItemPathFinder`, `LuaJob`, `SpatialCacheFiller`, plus the topology and adjacency services.

## A* in detail [CONFIRMED]
- `AStarPathFinder::Work` (`0x180B50020`): atomically sets `Simulation-subobject+0x50 = 10` (a "current activity" marker, restored afterwards), calls the base `Tasklet::Work`, then **`FUN_180b500d0`** (the search step, `a_star_path_finder.cpp`; logs "exceeded max_steps", "open set is empty", "marking search as exhausted").
- Helpers (all in `a_star_path_finder.cpp`): `180b4b040` / `180b47f70` (expansion and costing), `180b442c0`, `180b4cab0`, `180b49180`, `180b49600`, `180b4d7e0` (976 lines; builds the `Path` result).
- Inputs read during expansion: `om::Entity`, the `om.mob` component (positions), `phys::CollisionTracker` (navigation grid), csg `Region`/`Cube`/`Point` geometry, and shared/weak-pointer reference counts (atomic, thread-safe on their own). One path (`18062ad50`, `om.entity`) takes a mutex.
- Outputs: results delivered through **`std::function` callbacks** (`set_solved_cb`, `set_search_exhausted_cb`, Lua-bound), so they must run on the main thread.

## Hazards for running jobs concurrently
| # | Hazard | Evidence | Mitigation |
|---|---|---|---|
| H1 | The main thread mutates entities, positions and collision state during the tick | Tick = Lua update + physics upkeep (§15) | Don't overlap with the tick. Run jobs in parallel **only inside the job phase**, while the main thread waits (fork-join), where the world is effectively frozen |
| H2 | **Navigation-grid tiles are built lazily and evicted** (`navgrid.tile_data_expire_time`, "evicting tile", `keepAlive.use_count() == 1` in `physics\nav_grid.cpp`) [CONFIRMED strings] | Searches can write shared tile caches | Per-tile or grid lock around tile-data creation (hook the tile-data getter), or pre-build tiles; eviction only outside the parallel phase |
| H3 | **Item/filter searches call Lua filters** (`std::function` filters in `ItemFinder`/`ItemFilterFinder`, Lua sampler shows `fast_call_filter_fn@ai_service.lua`) [STRONG] | Lua is single-threaded | Keep Lua-calling jobs serial on the main thread. Parallelize only pure-native searches (A*, possibly BFS without filters) |
| H4 | Solve and exhaust callbacks call into Lua | `set_solved_cb` / `set_search_exhausted_cb` | Queue completions and fire them on the main thread after the parallel phase, in a deterministic order |
| H5 | Scheduler and tasklet bookkeeping isn't thread-safe (status changes, priority queues, global id map) | `SetStatus`, `PriorityScheduler` vectors | Workers only run `Work`; status changes and requeueing happen on the main thread after joining |
| H6 | Global "current activity" marker (`+0x50` swap in `AStarPathFinder::Work`) | `LOCK` swap in decompiled code | Make it per-thread, or skip it on workers (profiling only) |
| H7 | Logging from workers | Logger thread-name/stream code | Disable verbose job logging in the parallel phase, or verify the logger is thread-safe |
| H8 | Determinism and save compatibility | Job completion order affects AI decisions | Deterministic merge order (by job id), keep per-job budgets |

## Proposed design (to validate)
1. Hook `ProcessJobs` (`FUN_18077b4b0`). Collect the runnable jobs whose types are on a native-safe allowlist (start with A* only).
2. Fork-join: run their `Work` slices on N worker threads with the same total time budget. Lua-touching jobs run serially on the main thread as today.
3. Join. Apply status changes and fire queued callbacks on the main thread in job-id order.
4. Guard navigation-grid tile creation (H2) with a lock in our hook.
5. Ship behind a feature switch, with the measurement hooks validating tick rate, job throughput and determinism on the 105 benchmark save.

## Measured: job time by type at 105 hearthlings [CONFIRMED]
Run `runs\20261116_054818`. New save **`saved_games\1794837264619` "100 Citizens Benchmark"** (9 crafters / 84 workers / 12 soldiers, more queued tasks). Window: 272 ticking seconds starting 30 s after unpausing. Hooks on every job class's `Work` (slot 2) with exclusive timing, plus a census of base `Tasklet::Work` calls by RTTI class.
- 18.48 ticks/s. Job phase = **424 ms/s = 42.4% of wall time**.

| Job type | ms/s | Share of job phase |
|---|---|---|
| `AStarPathFinder::Work` | **311.2** | **73.4%** |
| `TopologyService::Work` | 46.1 | 10.9% (one call reached **328 ms**: a spike source) |
| `SpatialCacheFiller::Work` | 33.4 | 7.9% |
| `ItemFinder::Work` | 24.8 | 5.8% |
| `ItemPathFinder::Work` (exclusive) | 2.8 | 0.7% (its inclusive time is mostly nested A*) |
| `ItemFilterFinder`, `LuaJob`, `AdjacencyService`, `BfsPathFinder` | ~0 | ~0% |
| unattributed (scheduler overhead) | | 1.3% |

- Whole-run counters: A* 2.57 M `Work` slices (~54 µs average, max 24.7 ms); `ItemPathFinder` inclusive 21.4 s vs exclusive 0.95 s, so ~15% of A* time is nested inside item pathfinders and ~85% is scheduled directly.
- Census of base `Tasklet::Work` callers: `EntityJobScheduler` 5.19 M, `AStarPathFinder` 2.57 M, `ItemPathFinder` 1.0 M, `LuaJob` 404. No unknown job classes.
- **Conclusion:** A* alone is ~31% of the simulation thread at 105 hearthlings and is the parallelization target. Topology spikes (up to 328 ms) are a separate stall target.

## Next design questions (from the measurement)
1. **Deferring completions**: the A* step builds the `Path` and fires `solved_cb` inside `Work` (`FUN_180b4d7e0`). On a worker, the callback invocation must be captured and replayed on the main thread after the join. Find the exact `std::function` invoke site(s) for solved/exhausted.
2. **Selecting work for the parallel batch**: decode how `FairTaskScheduler` picks the next entity and how `ProcessJobs` (`FUN_18077b4b0`) loops and checks the deadline, then design "run up to N A* slices from different entities in parallel per round".
3. **Nested A* inside `ItemPathFinder`** (~15%): leave serial at first.

## Round 2 reverse engineering (2026-11-16) [CONFIRMED unless marked]

**Job loop** (`FUN_18077b4b0`, the job phase):
```c
idle = FairTaskScheduler_IsIdle(sim->sched /*+0x1198*/);              // FUN_180b73170
while (!idle && !deadline_expired(sim + 0x1308)) {                     // FUN_18069c4e0
    FairTaskScheduler_RunOne(sim->sched, *(int*)(sim + 0x1640), 0);    // FUN_180b733e0 (round-robin per entity)
    idle = FairTaskScheduler_IsIdle(sim->sched);
}
```
`RunOne` → `EntityJobScheduler::Work` (`0xB720B0`) → `PriorityScheduler` run-one (`FUN_180ba1730`) → `task->Work(budget, flag)` (vtable `+0x10`) → `AStarPathFinder::Work` (`0xB50020`) → step `FUN_180b500d0`.

**Callbacks**: `set_solved_cb` wraps a Lua function into `std::function<bool(shared_ptr<Path>)>`, stored at **`pathfinder+0x78`** (impl pointer `+0xB0`) via `FUN_180b4d660`. `set_search_exhausted_cb` → `std::function<void()>` at **`+0xB8`** (impl `+0xF0`) via `FUN_180b4d5b0`.
- Solved invoke: in **`FUN_180b4d7e0`** (`bool keep = solved_cb(path)`), which writes `+0x270` and clears `+0x278` first.
- Exhausted invoke: in **`FUN_180b4cab0`**.
- In the step `FUN_180b500d0`: path found → `FUN_180b49600` (build path) → `FUN_180b4d7e0` → `FUN_180b4b040` → break. `max_steps` exceeded / open set empty → `FUN_180b4cab0` or `FUN_180b4b040` → break. Otherwise expand via `FUN_180b442c0` until the step budget is spent. **Code after each handler depends on its return value**, so handlers can't simply be skipped on workers.

**Runtime call evidence** (WPR, 34-hearthling run, 178 samples with the A* step on the stack): **12.4% are inside the solved handler running Lua** (`lua_pcall` → AI `start_thinking` …), i.e. **~88% of A* time is the search proper**. The search spends most of its time in navigation-grid code: `FUN_18064b040` (33% / 22% call sites), `FUN_1806626e0`, `FUN_180662950`, `FUN_180652b00`, `FUN_1806531b0`, `FUN_18067de90`, `FUN_180675500`, `FUN_18066d8d0`, `FUN_180671570/630/6f0`, `FUN_18067a810`. Leaf `FUN_18034f620` 12.4% (unidentified; also in the Lua path).

**Shared writes found on the search path**
- **H9 — `FUN_18067a810`** (tile collision-tracker iteration): plain `tile+0x118 += 1 … -= 1` around the walk (the engine's `_iteratingThroughTrackerCount`; edits assert it's 0 in `nav_grid_tile.cpp`). **Fix: striped per-tile lock around the function.**
- **H2 — `FUN_180652b00`**: `operator new(0x128)` plus `grid+0x1A0 -= 1`, i.e. on-demand tile creation [STRONG]. **Fix: migration point** (park the fiber; the main thread builds the tile).
- `FUN_180675500`'s allocation is logging boilerplate (`operator new(0x10)` + `std::locale`), so it's harmless. Tile eviction (`FUN_180661a70`) runs only in physics upkeep during the tick, never in the job phase.

## Design v2: batched A* with fiber migration
1. **Batching at the leaf, selection unchanged.** On the main thread in the job phase, when `AStarPathFinder::Work` is entered directly from the scheduler (not nested inside `ItemPathFinder`), record `(pathfinder, budget, flag)` in a batch and return immediately. The scheduler moves on to the next entity as usual; the task stays active, so the scheduler's state is untouched.
2. **Flush the batch** when the same pathfinder comes round again, when it reaches N entries, or before the job loop would exit (deadline/idle). Then run the batch:
   - **Parallel phase:** K worker threads each run batched `Work` calls, every call inside its own fiber. The main thread does nothing else, so the world is frozen apart from the searches.
   - **Migration points:** the solved and exhausted handlers (`FUN_180b4d7e0` / `FUN_180b4cab0`), tile creation (`FUN_180652b00`), and **any Lua API call from a worker** (IAT hooks on stonehearthd's `lua-5.1.5.dll` imports as a safety net). Reaching one **parks the fiber**.
   - **Join, then serial tails:** the main thread resumes parked fibers one by one in job-id order. The rest of each step (Lua callback etc.) runs on the main thread exactly as before, with no worker running.
3. **Locks:** striped per-tile lock around `FUN_18067a810`. The `+0x50` activity marker swap is atomic and profiling-only, so it can stay.
4. **Semantics change (accepted, to be measured):** a search in batch N doesn't see world changes made by callbacks of other searches in the same batch. Each search effectively sees the world slightly earlier. No data corruption, but not bit-identical to serial order.
5. **Rollout:** feature switch `astar_parallel`. Stage A: 1 worker (validates batching and fiber migration with no real parallelism). Stage B: 2 → 4 → N workers. Each stage is measured on the 100-tier benchmark save (tick rate, job phase ms, A* throughput = solved paths/s, crash-free soak).

## Stage A test #1 — FAILED (2026-11-16 06:22–06:37, run `runs\20261116_062251`)
Setup: 1 worker; batching + fibers; migration points = solved handler, exhausted handler, `FUN_180652b00` ("tile creation"), and all 80 Lua imports (guard stubs); striped lock around `FUN_18067a810`. Save "100 Citizens Benchmark".
- It ran ~12 min at 17–19 ticks/s. 3,330 batches with **avg 3.5 items** (3,245 carries: the round-robin returns to the same pathfinder quickly). Parks: **11,388 at `FUN_180652b00`** (nearly every item), 70 solved, 0 exhausted, 0 Lua. Parallel phase 115 ms vs serial tails 1,195 ms in total.
- **06:35:21 engine assertion `!restart_search_` (`a_star_path_finder.cpp:1237`)**, then **`took 92925 ms to process job list`** (the simulation froze, with server and worker threads both waiting at 0% CPU), then the game went down through its own crash reporter (no WER dump). The feature was switched off (`astar_parallel=0`).

**Root causes (my design errors, STRONG):**
1. **Lua ran in the middle of another search's step.** `FUN_180652b00` is **not** rare tile creation: it runs in almost every search, mid-step. Parking there and then running other items' tails (Lua callbacks) let Lua change a pathfinder (restart request) while its step was suspended halfway. The serial engine never allows that, hence the `!restart_search_` assertion.
2. **Parking while holding a tile lock.** `FUN_180652b00` is reached inside `FUN_18067a810` (the tile walk), so a parked fiber kept its stripe lock and the next item on the worker blocked on it. Worker and main then waited on each other.

## Design v3 (to implement as Stage A2)
1. **No mid-step parking.** `FUN_180652b00` becomes a **global-lock section** during the parallel phase, not a migration point. Re-examine what it actually does first.
2. **Park only at step boundaries:** the solved and exhausted handlers (and the Lua guard as a safety net, which should log loudly if it ever fires).
3. **Stop at the first park:** when an item parks, workers take no new items this round. With 1 worker this reproduces **exactly the serial order** (items before the parked one finished without touching Lua; items after it run in the next round, after its callback). Zero behaviour change.
4. **Before N > 1 workers:** several in-flight items can park in the same round. Then an earlier tail's Lua could restart a later parked pathfinder. Fix: hook the pathfinder's restart/destination-change entry points and **queue such calls for parked pathfinders until their own tail has finished**. Locate the `restart_search_` field and its writers first.
5. **No lock may be held across a park:** assert it in `park()` and log loudly if it happens.

## Stage A2 test — FAILED (2026-11-16 06:41–06:46, run `runs\20261116_064149`)
Setup: design v3, 1 worker. `FUN_180652b00` and `FUN_18067a810` under one re-entrant nav lock (not park points); parks only at the solved/exhausted handlers and the Lua guard; stop-at-first-park rounds.
- 9,908 batches, 105,054 items (avg 10.6), 19,294 rounds. Parks: **Lua guard 7,826**, solved 1,942, exhausted 40. Parallel phase 17.6 s, tails 2.1 s.
- **`park_with_lock` 9,808**: the first one (06:43:56) came from a Lua call reached **inside the nav-locked section**, so `FUN_180652b00`/`FUN_18067a810` or their callees lead into Lua. Every later report is a leaked counter: the guard's destructor ran on the main thread after resume, and the critical section was entered on the worker but left on main.
- **06:45:10 engine assertion `enabled_` (`a_star_path_finder.cpp:932`) on the worker thread**, followed by a C++ exception (`0xE06D7363`) inside batched `Work`, caught by our SEH handler (so the game did not close), then `took 10515 ms to process job list`. Cause: a pathfinder **disabled by Lua between rounds** still ran its batched slice. The status check runs only once per flush, and `enabled_` is a separate A* flag, not the Tasklet status.

**Lesson [CONFIRMED by counts]:** the assumption "an A* step is pure native code until its final callback" is false. Lua is reached mid-step frequently (~65 per second at 105 hearthlings).

## Probe results (2026-11-16 06:55–07:03, run `runs\20261116_065539`, no behaviour change, 0 assertions) [CONFIRMED]
| A* slices | count | time | share of time |
|---|---|---|---|
| direct (from the scheduler), pure native | 1,165,551 | 57.9 s | **74%** |
| direct, Lua only inside solved/exhausted callbacks | 22,353 | 14.1 s | 18% |
| direct, **Lua mid-step** | 75,176 | 6.3 s | 8% |
| nested (inside `ItemPathFinder`), pure native | 209,728 | 9.8 s | 89% of nested |

- Lua API calls: 27.3 M mid-step, **100% of them inside the nav-grid section** (`FUN_18067a810` tile walk / `FUN_180652b00`); 216 M inside the handlers (AI callbacks).
- **Source: door movement guards.** `stonehearth/components/door/door_component.lua` (vanilla) and ACE's `ace_door_component.lua` put a `movement_guard_shape` on doors whose pass check is a Lua filter (non-hostile to the owner, plus ACE critter/size/pasture-animal rules) wrapped in a native `FilterResultCache` (`stonehearth.ai:create_filter_result_cache`). Expanding through a door tile asks the cache; a miss runs the Lua filter.
- The stack capture came back empty: the Lua guard stubs have no unwind info, so `RtlCaptureStackBackTrace` stops at them. Fix if needed: register `RUNTIME_FUNCTION`s for the stubs (`RtlAddFunctionTable`).
- **Field offsets** (from the `a_star_path_finder.cpp` assertions): **`enabled_` = byte `pf+0x14E`**, **`restart_search_` = byte `pf+0x14D`** (the constructor writes dword `0x100` at `+0x14C`), `+0x14C` = another state flag.
- **Ceiling:** about 76% of all A* time is pure native, i.e. **~23% of the server thread at 105 hearthlings** could move to other cores.

## Design v4 → Stage A3 (1 worker, exact serial semantics)
1. **Check before every item, not once per flush:** a worker starts an item only if `Tasklet status (+0x40) == 0` **and `enabled_ (+0x14E) != 0`**; otherwise skip. With 1 worker the main thread is blocked during rounds, so the only place a pathfinder can be disabled is an earlier tail, and that runs before the next round.
2. **Mid-step parks are allowed with stop-at-first-park and 1 worker.** The parked item's continuation runs alone on the main thread (no other Lua in between), which is serial-equivalent. Door-filter Lua is then just a park.
3. **No nav locks with 1 worker** (no concurrency); this also removes the lock-leak bug from A2.
4. Optional, for the speedup later: **warm the door filter caches** on the main thread for the batch's entities before a round, so searches rarely park. Verify that an FRC cache hit is native-only.
5. **Before N > 1 workers:** lock release and reacquire across parks, plus restart/disable deferral for in-flight items.

## Stage A3 test: correctness PASSED (2026-11-16 07:10–07:16, run `runs\20261116_071005`, 1 worker, 105 hearthlings, 1×)
- About 220 s unpaused, 3,555 ticks. **0 assertions, 0 crashes, 0 failed exceptions, 0 park-with-lock errors, no stall.** [CONFIRMED]
- **Where searches ran:**
  - 876,946 A* `Work` calls ran on worker fibers: 89,773 batches, average 9.8, max 64.
  - 199,555 ran directly on the main thread (outside a flush).
  - 7,055 were skipped at start as stopped or disabled. That is the v4 per-item check working.
- **Pauses:** 66,811 mid-step Lua (door filters), 9,428 in the solved handler, 772 in the exhausted handler. That is about 8.8% of items. There were 163,819 rounds (stop-at-first-park).
- **Time:** flush 73.3 s, made up of a 58.6 s parallel phase plus a 14.7 s serial tail (parked items resumed on main). That is **20.6 ms/tick, against 17.4 ms/tick for A\* in the baseline**. The parallel phase averages 67 µs per item, against 54 µs per A\* `Work` in the baseline.
- **Tick rate:** 17.0 ticks/s steady state (07:14:25 → 07:16:38) against 18.48 in the baseline. Frame periods shifted from mostly 50–56 ms to mostly 53–60 ms. That is **about 5–10% slower with 1 worker** [MEASURED, but the baseline is a 16-minute run, not the same protocol].
- This is expected: with 1 worker the main thread just waits, so it can't be faster.
- **Overhead sources [HYPOTHESIS]:**
  - (a) `CreateFiberEx`/`DeleteFiber` for every item: about 877k stack allocations and frees.
  - (b) About 1,000 rounds/s of event handoffs between threads.
  - (c) Cross-core cache traffic.
- **Next:**
  1. Fiber pool: reuse fibers through a looping fiber proc, and recycle a parked fiber after its tail finishes.
  2. A cheap handoff for short rounds (spin briefly before waiting on the event).
  3. A same-protocol A/B (parallel=0 vs 1, 30 s settle + 3 min) before Stage B.
- **Stage B ceiling:** about 76% of A\* time is pure native, i.e. about 13 ms of a 50–55 ms tick that could be spread across workers at 105 hearthlings.

## Stage A4: overhead reduction (2026-11-16, built; A/B pending)
- **Fiber pool:**
  - A pool fiber runs `run_item → state=3 → switch back` in a loop, so each fiber's stack is created once and reused.
  - Free fibers sit in a lock-free `SLIST`. A parked fiber returns to the pool after its tail finishes on the main thread.
  - A fiber that hit an exception is dropped, not reused.
- **Round handoff:**
  - The per-worker start/done events are replaced by a round generation counter, a busy countdown and one shared "all done" event.
  - Both sides spin with `pause` before blocking: workers wait up to `astar_spin_us` (default 100 µs) for the next round. The main thread waits up to 5 ms for the round to finish, since it has nothing else to do.
  - `astar_spin_us=0` gives pure events.
- **Inline mode (`astar_workers=0`, diagnostic):** the main thread runs the round itself on the same pooled fibers with the same park points. It never does a thread handoff. This separates fiber and batching cost from thread and cross-core cost.
- **New stats:** `worker_busy_ms` (handoff cost ≈ `parallel_phase_ms` − `worker_busy_ms`), `fibers_created`/`reused`/`dropped`, `spin_us`.
- **Benchmark:** `tools\bench_run.ps1` runs fully automatically, with no user action:
  - writes `features.ini`, launches, waits for load and for the UI;
  - unpauses through DevTools with `radiant.call('stonehearth:set_player_game_speed', 1)`;
  - settles 30 s, measures 180 s, closes the game;
  - appends a row to `runs\bench_results.tsv`.
  - `-AffinityMask` emulates smaller CPUs.

### Stage A4 A/B results (2026-11-16 07:26–07:46, `runs\bench_results.tsv`, same protocol: auto-load benchmark save, 30 s settle, 180 s window) [MEASURED, single runs, noise not yet measured]
| | vanilla (`073310`) | 1 worker + pool (`072633`) | inline, no thread (`073942`) |
|---|---|---|---|
| ticks/s (1×, target 20) | 16.81 | 16.40 (−2.4%) | 16.67 (−0.8%) |
| server work/tick (wall − idle) | 54.3 ms (91% busy) | 57.6 ms | 56.4 ms |
| A\* total/tick | 21.9 ms (direct) | 3.2 direct + 21.3 flush ≈ 24.5 | 2.9 + 20.7 ≈ 23.6 |
| per batched search | 60.7 µs per direct call (incl. handler Lua) | 50.9 µs on worker | 48.9 µs |
| parallel-phase handoff overhead | — | 0.16 ms/tick (17.12 phase vs 16.96 worker busy) | — |
| fibers created | — | 1 (1.12 M reuses) | 1 |
| assertions / lock errors / exceptions | 0 | 0 / 0 / 0 | 0 / 0 / 0 |
- **The fiber pool works.** Cost per search on the worker dropped from 67 µs (A3) to 51 µs, so creating a fiber per item cost about 16 µs. The round handoff (spin + events) is now negligible.
- **Remaining 1-worker overhead is about 3 ms/tick:**
  - About 2 ms is batching/fiber bookkeeping (visible in inline mode). That includes RunOne flush checks, strong-ref inc/dec and per-round QPC. It also includes the 80 Lua guard stubs, which tax every engine→Lua API call even outside A\*.
  - About 1 ms is the cross-core cost of the worker (about 4% slower per search than inline).
  - Single runs: 1–2% differences may be noise. Measure repeat variance before Stage B decisions.
- **Vanilla is server-bound at 105 hearthlings** (91% busy, 16.8 of 20 ticks/s), so server time saved turns directly into tick rate.
- **Stage B projection [HYPOTHESIS]:** about 17 ms/tick of parallel phase. With 4 workers, ideally about 4.3 ms; realistically 7–9 ms because parks cut rounds short (84% of parks are door-filter Lua). That saves about 8–10 ms/tick of 54 (15–18%), roughly 19.5–20 ticks/s at 1×.

### Stage B prerequisites (refined by the A4 data)
1. **Item-owned nav lock instead of a `CRITICAL_SECTION`.**
   - Door-filter Lua parks happen inside the nav-locked tile walk, so with N > 1 a parked fiber holds the lock.
   - Lock owner = `PItem*` (recursive by item), so the tail on the main thread can release it.
   - A worker that finds the owner parked parks itself (reason `nav_wait`). Its tail on main runs with no locking, since no workers run during tails.
2. **Deferral of Lua-side changes to parked searches.**
   - With N > 1, several items can park in one round. Item k's tail (solved-handler Lua) could stop, restart or disable item j's pathfinder (j > k) while j is parked mid-step. That is the Stage A `!restart_search_` crash.
   - Fix: hook the native AStarPathFinder methods Lua uses (start/stop/restart/destination changes: find the writers of `+0x14D`/`+0x14E`). If the target is parked in this flush, queue the call until j's tail finishes.
   - Items that completed in the round are only reordered relative to earlier tails. That is the same kind of freedom the scheduler already has, not a crash risk.
3. **Door FRC pre-warm** (fewer parks means longer rounds and better scaling). First verify that an FRC hit stays native.
4. **Optional overhead trims:** guard stubs only active during rounds (patch the IAT in and out, or a cheap flag check first), and batch the remaining ~3 ms/tick of direct A\* calls.

## Stage B reverse engineering (2026-11-16) [CONFIRMED from the decompile unless marked]
- **A\* Lua bindings** (registration function `0xEC0E50`, recovered with `tools\ghidra\MemberPtrBindings.java`):

  | Lua method | Native function |
  |---|---|
  | `set_source` | `0xB4D710` |
  | `add_destination` | `0xB39070` |
  | `remove_destination` | `0xB4AA20` |
  | `get_solution` | `0xB46650` |
  | `reset` | `0xB4AF30` |
  | `start` | `0xB4F760` |
  | `restart` | `0xB4BF60` |
  | `destroy` | `0xE39070` |
  | stop path | `0xB4FB90` |

- **Flags:**
  - `restart_search_` (`+0x14D`) is set only by `restart` `0xB4BF60` (and the constructor), and cleared by `0xB4B040`.
  - `enabled_` (`+0x14E`) is set by `start` `0xB4F760` and cleared by `0xB4FB90`, which is "stop": `restart` + `enabled_=0` + status idle via `0xB319F0`.
  - `+0x138` is the exhausted flag: set by `OnExhausted`, cleared by `restart`.
  - Destinations live in `vector<shared_ptr<Dst>>` at `pf+0x280..0x288`.
- **Who calls `restart`:** stop, reset, `set_source`, `0xB477C0` ("path finder dst changed": native destination tracking) and `0xB49B90` (internal remove-destination).
  - `0xB49B90` erases the destination shared_ptr from the vector **before** calling `restart` ("entity destination removed").
- **The step `0xB500D0`:**
  - Asserts `enabled_` on entry and handles a pending restart first.
  - Later asserts `!restart_search_` (also in `0xB439E0`, `0xB43DB0`, `0xB442C0`). A restart arriving mid-step is fatal; that is the Stage A crash.
- **`OnSolved` (`0xB4D7E0`, args: pf, path vector, `Dst*`)** reads the destination (`get point of interest`) before calling the Lua callback.
  - If that destination were erased while a search waits at `OnSolved` entry, this becomes a use-after-free. In vanilla this can never happen, because search + `OnSolved` run in one step.

## Design v5 → Stage B (N workers)
1. **Item-owned nav lock.**
   - Owner = `PItem*` with a recursion depth, so a fiber can migrate to main and release it there.
   - A worker that finds the owner running spins. One that finds the owner parked parks itself (`nav_wait`).
   - Door-filter Lua runs inside the locked tile walk, so its parker is always the lock owner. At most one door-Lua park per round.
2. **Rounds:** stop claiming new items only after a Lua or `nav_wait` park. Handler parks (solved/exhausted) don't end the round. Completed items are only reordered relative to parked items' handlers, which is the same freedom the scheduler already has.
3. **Two-phase tails on main (no workers running):**
   - **T1:** resume the lock owner first, then the other mid-step parks (`nav_wait`), in batch order. Handlers park again on main (`t_parkHandlers`), so the only Lua in T1 is door filters (read-only). After T1, every parked search has finished its search part and waits at a handler entry. No search is mid-step or mid-walk, and the lock is free.
   - **T2:** run the handler-parked items in batch order.
4. **Early completion.** Pre-call stubs on `restart` `0xB4BF60`, `start` `0xB4F760`, `add_destination` `0xB39070`, `remove_destination` `0xB4AA20`, dst-changed `0xB477C0`, internal remove-dst `0xB49B90` and `destroy` `0xE39070` (pf = `*rdx`).
   - During tails, if the target pf is a parked item of this flush, its tail is run to completion first (nested, on its own fiber), then the original call proceeds.
   - Equivalent serial order: the parked search's whole step ran before the mutating Lua.
   - Counted per kind. Any early completion during T1 is counted separately, since none is expected there.
5. **Optional:** the main thread also runs items during the round (`astar_main_helps`), giving workers + 1 executors.

## Stage B test #1: CRASHED (2026-11-16 08:15–08:17, run `runs\20261116_081518`, 2 workers)
- Faults started the moment the world finished loading. Every one was an access violation inside batched A\* steps on both workers:
  - first at RVA `0xB3BE40` and `0xB48780`: hash-table chain walks (`key % buckets`, `node+0x10` next) that hit a garbage node;
  - then repeatedly at `0x155082E` on the same two pathfinders. The game died about a minute later.
- **Cause [CONFIRMED by decompile]: `core/caching_allocator.cpp`**, the engine's small-object allocator, is not thread-safe.
  - Free lists per size < 512 B live at `alloc+0x38`; a big-block cache at `+0x1060`; stats at `+0`.
  - Entry points: `Allocate` `0x1551A80` (107 call sites) and `Deallocate` `0x1551AA0` (118 call sites). Nothing calls the inner functions directly.
  - A\* containers store the allocator pointer at `container+0x30` and share one instance. Two workers popping the same free list hand out the same block twice, which corrupts the search hash tables.
- 1 worker (A3/A4) never ran two steps at once, which is why those runs were clean.
- **Fixes:**
  - Hook both entry points with an `SRWLOCK`, taken only while a round runs with more than 1 executor (RAII, since `Allocate` can throw). Contention is counted (`alloc_contended`).
  - **Fail-safe:** the first exception in a batched search sets `g_parFailed`, so no more batching and the vanilla path is used for the rest of the session.
- The UI-stuck label on that run was wrong: the game had already exited. `bench_run.ps1` now reports CRASHED.

## Stage B test #2: assertion, fail-safe worked (2026-11-16 08:21–08:28, run `runs\20261116_082144`, 2 workers + allocator lock)
- No memory faults; the allocator lock fixed test #1.
- 11 s after unpausing, a worker hit `Assertion Failed: startRect.GetMin().y != endRect.GetMin().y (a_star_path_finder.cpp:49)` in `FUN_180B3F4F0`, a cell-pair box check whose boxes come from `FUN_180671630`. The engine raised a C++ exception (`0xE06D7363`).
  - The fail-safe disabled parallel A\*, and the game continued on the vanilla path.
- **Cause [CONFIRMED by decompile]: the nav grid's one-entry tile cache.**
  - Layout: coordinates at `grid+0x158..0x160`, tile pointer at `+0x168`, plus an iterator cache at `+0x1D0/+0x1D8`.
  - The cache is written by **both** `GridTile` `0x652B00` (get-or-create; we already locked it) **and `FindTile` `0x6531B0`** (non-creating lookup; it was unlocked). The coordinates are written before the pointer, so a concurrent caller gets a coordinate match with the previous tile's pointer: the wrong tile.
- **Fix:**
  - Lock `FindTile` with the item-owned nav lock.
  - Give both functions a per-thread one-entry tile cache for worker calls, valid for one round. Tiles are only evicted in the tick, and the cache epoch is bumped at each round start. Repeats skip the lock (`tile_tls_hit_%`).
  - No other nav-grid function touches that cache. A scan of all functions that touch both `+0x158` and `+0x168` found only these two in nav-grid code.

## Stage B test #3: heap corruption + no speedup (2026-11-16 08:28–08:34, run `runs\20261116_082831`, 2 workers, allocator lock + tile-cache fix)
- **No assertions and no SEH-caught exceptions.**
  - `early_completions` 0; mutator calls happened (65k restarts, 28k starts, ...) but never hit a parked search.
  - `nav_leftover` 0.
- **The game died after 147 s** of the measured window with `0xC0000374` STATUS_HEAP_CORRUPTION in `_free_base`, on a worker fiber. Dump: `baseline\runtime\crash_stageB_0834\`.
- **Crash stack:** A\* step `0xB51589` → `0x6626E0` → `0x67B1D0` → `0x662950` (calls GridTile) → `0x67DE90` → **`0x67CA30`** → `0x6764B0` → `0x676740` → `0x670D50` (vector realloc) → free.
- **`0x67CA30` is a lazy per-tile rebuild.**
  - `param_1` = tile, `tile+0x10` = grid. It writes `tile+0x11C/+0x120`, calls `GridTile` for neighbours, and reallocates the tile's vectors.
  - Two workers touching the same stale tile both rebuild it, so the old vector is freed twice. [CONFIRMED path; the precise dirty-flag logic is not yet decoded]
- **Performance (2 workers vs 1):**
  - The parallel phase was 15.0 ms/tick vs 17.1, but worker CPU was 27.8 ms/tick (89 µs per search vs 51).
  - **Nav-lock spinning: 237k spins/tick.** Tile lookups run at about 158k/tick (434M locked + 39M thread-local hits), and the one-entry per-thread cache only hits 8%.
  - The global nav lock therefore serializes the workers. Ticks/s 16.25 (vanilla 16.81).
- **Conclusion: the nav grid was written for one thread.** It has a shared lookup cache, lazy per-tile rebuilds that reallocate, and non-atomic tracker counters, and A\* is dominated by grid access. Locking each access serializes the search; skipping a lock corrupts memory.
- **A real speedup needs "read-only rounds" [DESIGN, not started]:**
  1. Bring every tile a round may touch up to date on the main thread before the round (find the dirty-tile mechanism; possibly rebuild all dirty tiles).
  2. Lock-free tile lookup for workers that never writes the grid cache: our own read-only find on the hash map at `grid+0x170`.
  3. Per-tile (striped) locks for the tracker walk instead of one global lock.
  4. Tile creation during rounds stays exclusive, or parks to the tails.
  - That is a multi-day reverse-engineering effort with corruption risk. Its ceiling is the projected 15–18% server tick at 105 hearthlings.

## Nav-grid tile decoding (2026-11-16) [CONFIRMED by decompile]
- **A\* neighbour expansion over subspaces** (walkable regions per 16³ tile and height level).
  - `0x6626E0` walks a subspace's neighbour directions. For each one it calls `0x662950`, which does `GridTile(neighbour)` → `0x67DE90(tile, level)`.
  - `0x67DE90` = Touch(tile) + EnsureCurrent(tile, 0) + the subspace list at `tile+0x68`.
- **Touch `0x67CD10`:**
  - `tile+0x110` = frame stamp (`0x657060` is a pure read of `grid+0x1E0 + grid+0x1E4`).
  - If `tile+0x68 == 0`, allocate 0x9C8 bytes of subspace data. Two racing threads both allocate, and the second deletes the first one's object.
- **EnsureCurrent `0x67CA30(tile, freeTemp)`:**
  - Touches the tiles at y±1 (`GridTile`), compares their versions (`+0x11C/+0x120`) and dirty flags.
  - If anything is stale, it rebuilds (`0x6764B0` / `0x676740`, which reallocate vectors) and may notify the grid (`0x658240`).
  - With `freeTemp=1` it frees neighbour data it had to create.
- Every "read" of a tile therefore writes shared memory. That is why a global lock serializes the search and skipping the lock corrupts memory.

## Design v6: read-only rounds for tiles (implemented 2026-11-16, under test)
1. **Shared tile-lookup table** `(grid, x, y, z) → tile*`.
   - Lock-free reads (per-slot seqlock); written only by the nav-lock holder after a locked `GridTile`/`FindTile`.
   - Epoch = job phase, since tiles are only evicted in the tick. The per-thread one-entry cache stays as a first level.
   - Workers no longer rewrite the engine's one-entry cache on hits.
2. **"Verified this round" table** `tile* → round epoch`.
   - The first worker to Touch or EnsureCurrent a tile in a round takes the nav lock and runs `Touch(tile)` + `EnsureCurrent(tile, 0)`. Using flag 0 means no neighbour frees during rounds, which only keeps some memory a little longer. It then marks the tile.
   - Later Touch/EnsureCurrent calls on that tile in the same round return immediately, without the frame stamp, so the access is read-only.
   - No Lua runs during a round, so a refreshed tile can't go stale before the round ends.
   - Nested calls made during the refresh run the originals directly (`PItem::inEnsure`, per item, so it survives a park).
3. **Unchanged:** the tracker walk `0x67A810` keeps the global item-owned lock; GridTile creation is under the lock; the allocator lock and fail-safe stay.
- **Known assumption:** every reader of `tile+0x68` data goes through Touch/EnsureCurrent first. That holds for every path decoded so far (`0x67B1D0`, `0x67DE90`, `0x67CA30`).

## Stage B v6 test: FIRST STABLE + FASTER RUN (2026-11-16 08:51–08:58, run `runs\20261116_085144`, 2 workers) [MEASURED, single run]
- Full 180 s window: **0 crashes, 0 assertions, 0 caught exceptions, fail-safe not triggered**, 1.40 M searches batched, `nav_leftover` 0.
- **17.21 ticks/s vs vanilla 16.81 (+2.4%); server work 51.3 ms/tick vs 54.3 (−5.4%).**
  - Parallel phase 12.9 ms/tick (1 worker: 17.1); worker CPU 23.0 ms/tick, 57 µs per search (1 worker: 51).
  - Frames ≤ 56 ms: 72.7% (vanilla 72.8%).
- **Tiles:** 98.2% of lookups served lock-free (TLS + shared table); 94.1% of Touch/Ensure calls skipped as verified this round.
- **Remaining contention:**
  - 58k nav-lock spins/tick: tracker walk, 37.6M first touches (per-round epoch), 1.8% lookup misses.
  - Allocator contended 5.3%.
  - 35.7k door-Lua parks + 30.4k nav_wait parks end rounds early (85.6 rounds/tick).
- **Next:** noise (vanilla and 2w repeats), 4 workers, main-helps. Then cut contention: striped tracker-walk locks, door FRC pre-warm, possibly per-flush verification with dirty tracking.

## Stage B v6 matrix (2026-11-16 08:51–09:24, same protocol, `runs\bench_results*.tsv`) [MEASURED]
| config | ticks/s | server ms/tick | parallel phase ms/t | tail ms/t | µs/search | nav spins/t | alloc contended | frames ≤ 56 ms |
|---|---|---|---|---|---|---|---|---|
| vanilla (073310) | 16.81 | 54.3 | – | – | 60.7 direct | – | – | 72.8% |
| vanilla_r2 (085832) | 16.92 | 55.4 | – | – | – | – | – | 78.3% |
| 2 workers (085144) | 17.21 | 51.3 | 12.9 | 4.1 | 57 | 58k | 5.3% | 72.7% |
| 2 workers r2 (091130) | 15.84 | 59.9 | 14.0 | 4.8 | 61 | 70k | 5.8% | 55.4% |
| 4 workers (090459) | 16.19 | 56.9 | 8.4 | 5.1 | 86 | 160k | 16.8% | 52.8% |
| 2 workers + main (091810) | 16.08 | 58.4 | 11.0 | 5.9 | 49 | 128k | 11.9% | 53.6% |
- **Stability: 4 parallel runs with 0 crashes, 0 assertions, 0 caught exceptions, fail-safe never triggered.** v6 is safe on this save.
- **Speed: no reliable win yet.**
  - Run-to-run noise is about ±4%: the two 2-worker runs gave 17.21 and 15.84, because the simulation diverges between runs.
  - Averages: vanilla 16.87, 2 workers 16.53, 4 workers 16.19, 2 workers + main 16.08.
- **Why the gain is eaten:**
  - The parallel phase does shrink with workers (1 → 2 → 4: 17.1 → 13.5 → 8.4 ms/tick).
  - But the serial tail (4–6 ms: handler Lua + door-Lua continuations) and direct A\* (3–4.5 ms) remain.
  - Contention grows with workers: nav spins 58k → 160k per tick, allocator contention 5% → 17%, µs per search 57 → 86.
  - Door-Lua parks (about 10/tick) end rounds and trigger nav_wait cascades (9–29 per tick).
- **Ceiling with the current structure:** main-thread A\* cost of roughly tail + direct + overhead ≈ 8–9 ms vs about 22 vanilla, i.e. at most about 13 ms/tick (about 24%).
- **Levers, by expected value:**
  1. Door-filter cache pre-warm or native door check. This cuts door-Lua parks, round breaks and nav_wait, shortens the tail, **and speeds up vanilla single-thread A\* too** (about 8% of A\* time).
  2. Striped per-tile locks for the tracker walk `0x67A810` instead of one global lock.
  3. Fewer rounds per flush and a cheaper round sync.
  4. Better measurement: repeat each config 2–3× or use longer windows (noise ±4%).

## Door filter cache fix (2026-11-16, `door_frc=1`) [CONFIRMED]
- **Root cause.** `AiService:create_filter_result_cache` (vanilla `ai_service.lua:645`) creates *every* FilterResultCache with `INVALIDATE_ON_MOVE | INVALIDATE_ON_PLAYER_ID_CHANGED`. Flags live at `frc+0x10` (bit 0 = move, bit 1 = player id), verified live: every cache shows `0x3`.
  - Door filters (vanilla `door_component.lua`: hostility; ACE `ace_door_component.lua`: + mob size and pasture tag) are location-independent.
  - Every step a visitor took discarded its cached door answer, so the door Lua reran.
- **Fix (engine-side, no mod files touched).**
  - Hook `FilterResultCache::set_filter_fn` `0xB8AD40` (stolen 7). After the original runs, if the description at `frc+0x90` contains `"door movement_guard_shape frc"` and the flags are exactly 3, set them to 2.
  - Player-id changes still invalidate. Diplomacy changes still `clear()`. AI reconsider events still clear entries.
  - Patched in the benchmark save: `player_1` and `steam_1` door caches. All other filter caches are untouched.
- **Effect (probe counts, baseline run `065539` vs `093938`):**

  | Per tick | Baseline | Door fix |
  |---|---|---|
  | Steps running door Lua | 15.8 | **0.13 (−99.2%)** |
  | Lua API calls in door filters | 5,028 | **41 (−99.2%)** |
  | Door-Lua time | 1.31 ms | **0.015 ms** |

  - Single-thread value: about 5–6% of A\* time.
  - Parallel value: removes about 84% of park causes (door-Lua parks and nav_wait cascades).
- Whole-run tick rate didn't show it in `door_vanilla` (16.06 ticks/s), because that run's whole workload was heavier (Lua, item finder, topology and traces were all up 10–40%). Run noise dominates single runs.
- **Upstream (side deliverable for the AOC/ACE dev):** create door caches with `FilterResultCache(FilterResultCache.INVALIDATE_ON_PLAYER_ID_CHANGED)` plus the same reconsider listener, instead of `stonehearth.ai:create_filter_result_cache`.

## Tracker walk `0x67A810` decoded (2026-11-16) [CONFIRMED]
- **Signature:** `(tile, begin, end, visitor)`.
- **Behaviour:** `tile+0x118 += 1`; for each tracker in the tile's linked list (next = `*node`, entity at `node[3]`), lock the entity weak ptr (`0x68A770`) and call `visitor->vfunc+0x10(tracker, entity)`. The door / movement-guard check lives inside that visitor. Stop early if the visitor returns true. Then `tile+0x118 -= 1`.
- **Reader only.** The single other user of `tile+0x118` is `0x679140` (tracker add/remove), which defers list changes while the counter is non-zero. Tracker changes happen only on the main thread (entity moves), never during a round.
- **Hazard between concurrent walks of the same tile:** only the non-atomic counter ++/--. A lost update leaves the tile "iterating" forever, so removals stay deferred. Walks of different tiles are independent.
- **Plan (striped locks):**
  - Hash `tile*` to one of 64 item-owned stripe locks (same mechanism as the nav lock: recursive by item, nav_wait park if the owner is parked).
  - **Deadlock rule:** a worker that holds any lock and must wait for another one parks immediately (nav_wait) instead of spinning. A worker holding no lock spins as today.
  - In T1 on the main thread, interleaving walks with refreshes is safe: refreshes modify subspace data, not tracker lists, and the counter stays balanced.
  - Do this only if the door-fix runs still show heavy nav-lock spinning. Add a walk counter to attribute lock acquisitions (walk vs first touch vs lookup miss).

## CPU policy (user decision, 2026-11-16)
- The game's official minimum is a dual-core, so the game itself keeps running on 2 cores.
- Parallel A* gets **its own minimum, 4 or 6 cores, chosen from core-limited benchmarks**:
  - At or above the threshold, it is an optional boost.
  - Below it, it is fully off: the exact vanilla code path, not even batching.
- The game already uses about 2 threads (server + client/render) plus the CEF renderer process. That leaves no spare core on 2-core CPUs and little on 4-core ones.
- **Decided threshold: 6 cores.** 4 cores is marginal (about 1 spare core) and stays off by default.
- **Setting (user decision, final framing): "CPU cores used" = 2 (normal game) / 4 / 6 / 8, plus Auto (default).**
  - The option is the total number of cores the game uses: the 2 game threads (server + render) plus workers. So 2 = vanilla (0 workers), 4 = 2 workers, 6 = 4 workers, 8 = 6 workers.
  - 8 stays only if the benchmarks show a gain.
  - Auto = the largest option ≤ physical cores − 2, capped at 6. That gives 4-core → 2 (normal), 6-core → 4, 8-core+ → 6. The "− 2" leaves room for the CEF UI process and the OS.
  - Manual override is allowed, e.g. a 4-core owner trying "4".
  - Every option above 2 needs Stage B (N > 1 safety) first.
  - Today it lives in `features.ini`. In Phase 5 it moves into game settings through a small settings mod writing `user_settings.json`, which the hook reads at startup.
- **Benchmark matrix (after Stage B):** workers {2, 4, 6, 8} × affinity limits {4, 6, 8, 16 cores} × vanilla. "8 threads" stays a manual option only if it shows a real gain on 12–16-core CPUs (expected: about 1 ms/tick over 4). The in-game option text should show the measured gains.

## Earlier plan: probe mode (done; results above)
Run A* **normally on the main thread**, but with the Lua guard stubs and nav hooks installed in "observe" mode: flag the thread while inside an A* step, and whenever a Lua API call (or a nav-locked function) happens inside one, capture the call stack (`RtlCaptureStackBackTrace`) and aggregate by calling engine function. Output: exactly which code paths go from a search into Lua, how often, and for which share of searches. Then decide:
- if a few identifiable paths (e.g. Lua destination filters): mark those searches non-parallel and run only pure-native searches in parallel;
- also find the `enabled_` field and re-check it (plus status) right before every item and every resumed tail.
1. **Time per job type**: hook slot 2 (`Work`) of each job class to split the 47% into A* / BFS / item finders / Lua jobs. This sets the parallelizable fraction.
2. Find the navigation-grid tile-data getter (`physics\nav_grid.cpp`) and confirm when tiles are built and evicted.
3. Confirm whether `ItemFinder`/`ItemFilterFinder`/`BfsPathFinder` call Lua inside `Work`.
4. Decode `FUN_18077b4b0` (the job-list loop and budget handling) as the fork-join insertion point.

---

## Design v7 (2026-11-18): read-only worker searches on the section-1 caches

### Smoke test of the current hook (built from 265978b, 2026-11-18, 100 save, 2 min)
- Run 20261118_043537: 0 asserts, all hooks installed, 0 cache mismatches, but **without the four new defaults**:
  `bench_run.ps1` still wrote `door_frc=0` and left out `cube_round_fix` / `pf_zombie_fix` / `dst_share` (fixed in the tool).
- Run 20261118_044218 with the real defaults: 0 asserts, 65 hook lines, cube rounding ON, destroyed-pathfinder fix ON,
  destination memo 315k hits of 381k calls, 2 door FRCs patched, 0 mismatches in every verify mode; 17.3 ticks/s, frames
  > 66 ms 6.7 % (2-min window right after load: not a benchmark).

### Why `astar_parallel` was parked (v6, 2026-11-16) [MEASURED]
- v6 was **stable** (4 runs, 0 crashes / asserts / caught exceptions) but **not reliably faster**: averages vanilla 16.87,
  2 workers 16.53, 4 workers 16.19, 2 + main 16.08 ticks/s, with ±4 % run noise (matrix above).
- The parallel phase did shrink (17.1 → 13.5 → 8.4 ms/tick for 1 → 2 → 4 workers), but contention grew with every worker:
  nav-lock spins 58k → 160k per tick, allocator contended 5 % → 17 %, µs per search 57 → 86. The serial tail (4–6 ms:
  handler Lua + door-Lua continuations) and direct A* (3–4.5 ms) stayed.
- Then section 1 (cheaper exact searches) took priority, because cheaper searches multiply any later parallel gain. Its
  caches (edge cache, modifier memo) are **server-thread-only by construction**, and the hook switches them off whenever
  `astar_parallel=1` (hook.log: "A* edge cache / modifier memo: OFF (not with astar_parallel)"). So today the two features
  exclude each other.

### What changed since v6
| Change | Effect on the parallel design |
|---|---|
| `door_frc=1` (default) | door-Lua runs in steps −99 % (15.8 → 0.13 per tick): v6's main round-breaker is gone |
| edge cache (≈97 % hits, smoke run 20261118_044218) | a hit reads validated data and only writes LRU stamps: a cross-tile expansion is **read-only** on a hit. Stale tiles (= would-be NAV parks): 0.84 % of calls at lookup + 0.43 % mid-replay (312k + 158k of 37.2 M calls in 2 min) |
| modifier memo (≈99 % hits) | the same for `B45070` (4 tiles per new node) |
| heap / portal / skip-dup-h / cube fix | pure functions of their inputs; only their statistics counters are shared |
| `dst_share` | runs only in `add_destination` / the destination change handler (Lua, main thread); never on the search path |
| `nav_ss_fix` | holds old linked subspaces (+1) until the next server frame start; a worker can never be their last owner |

### Hot list now (profile run 20261118_032204, 100 save, all fixes on, 482k samples; shares of the whole server thread)
- A* `Work B50020` / step `B500D0` **27.5 %** incl. Bench rows: A* 20.1 ms of 50.0 ms server work per tick on the 100 save
  (`best_100`, 40 %), 18.7 of 58.8 ms on the 200 save (`best_200`, 32 %).
- Inside the step: neighbour enumeration `64B040` 18.7 % (self 2.1 %), AddOpenNode `B3B200` 14.1 % (**self 4.9 %**, the
  largest single A* function now), std::function adapter `664380` 4.3 %, tracker walk `67A810` 4.2 % (the door check
  `6496A0` 3.9 % → `675500` 3.3 %), Pop `B47F70` 3.1 %, heuristic `B43DB0` 1.9 %, OnSolved `B4D7E0` 1.8 % (Lua tail),
  `B442C0` 1.6 %, cost factor `650B40` 1.4 %, FindTile `6531B0` 1.3 %, sparsepp find `66D8D0` 1.2 %, weak lock `261450`
  1.7 %, CachingAllocator `1550540` 1.1 %, ClearNodes `B3CD40` 0.95 %. Our hook code is 9.3 % of all leaf samples (mostly
  the A* caches, heap and portal code; per-function names need the matching pdb).
- Nested A* inside ItemPathFinder: 16.5 s of 262 s (6 %): stays serial.
- **Parallelisable ceiling [estimate]:** ~75 % of A* time is search proper (v4 probe: 74 % pure-native slices plus the
  non-Lua part of handler slices) ≈ 15 ms/tick on the 100 save. With 3 executors at 60 % efficiency that is ~6–8 ms/tick
  saved (12–16 % of server work); on the 100 save that reaches the 20 ticks/s cap.

### Principle
A worker never writes engine state that another thread can read. Every write on the search path is one of:
1. **avoided**: a validated read-only check proves the original would not write (the edge-cache predicate pattern);
2. **benign**: an idempotent same-value store (the LRU stamp), written only when it differs, so cores don't fight over
   the cache line;
3. **made thread-safe**: our own caches, statistics and the CachingAllocator;
4. **migrated**: the worker parks (fiber) and the main thread runs that part with no worker running (T1 tails, v5).

No nav lock on the worker path at all. v6's lock was correct but serialised the search (it is what made workers slower).

### Shared mutable state on the search path, and the v7 rule for each
| State | Written by (search path) | Rule in v7 | Tag |
|---|---|---|---|
| Grid one-entry tile cache `grid+0x158..0x168`, iterator cache `+0x1D0/+0x1D8` | `GetOrCreateTile 652B00`, `FindTile 6531B0`, on every lookup | workers never write it: read-only lookup = bounds check + the pure sparsepp find `66D8D0` + a per-thread one-entry cache | CONFIRMED (v6 ran without updating it) |
| GridTile creation (`new GridTile` 0x128, sparsepp insert, `grid+0x1A0`) | `652B00` when the tile is absent | park (NAV) | CONFIRMED |
| TileData creation (0x9C8, ctor `673CD0`) | Touch `67CD10` when `tile+0x68` is null | park (NAV) | CONFIRMED |
| LRU stamp `tile+0x110` = `grid+0x1E0 + grid+0x1E4` | every Touch | constant within a job phase (the clock moves only in `GameTick` → eviction `661A70`): workers store it only when it differs | CONFIRMED |
| Subspace rebuild (`EnsureCurrent 67CA30` → `676740` / `670D50`: frees the old layer vectors, notifies `658240`) | cross-tile visits, `67DE90` | read-only only when the edge-cache predicate holds (N data unchanged, not dirty, A/B present, `(flags&5)==0`, versions equal); else park (NAV) | CONFIRMED (predicate verified: 0 mismatches in millions of checks) |
| Lazy bitset / modifier refreshers, TileData flags `td+8`: bit 0 collision set 0 (`6739C0`), bit 2 set 2 (`673890`), 0x40 guards (`6764F0`), 0x80 modifiers (`676600`). Each walks the tile's trackers (`67A790` → `67A810`), rewrites 512 B and bumps `td+0xC` from the global `lock inc` counter `0x26281B8` | passability, modifier reads, `B45070`, `650B40` | a read-only accessor requires its flag clear, else park (NAV). The counter itself is atomic, and versions are only ever compared for equality | CONFIRMED (`6739C0` / `673890` decompiled 2026-11-18) |
| Tracker-walk depth `tile+0x118` (plain `++`/`--`) | `67A810` (door cells, refreshers) | v7.0: door cells park (DOOR). Later: a counter-free read-only walk (tracker lists change only on the main thread; `679140` defers changes while the counter is non-zero) | CONFIRMED (walk), HYPOTHESIS (counter-free safety) |
| Door FilterResultCache `693BC0` → `AD91A0` → `B88960` (Lua on a miss) | guarded cells only | v7.0: park (DOOR). Allow on workers only after RE shows a hit is read-only | OPEN (`B88960` not decoded) |
| Destination groups: `B92530` erases destinations whose `vfunc+0x10` says invalid (swap with last + release; the last release runs the Dst destructor, which removes its "pf dst" traces from the dm store) | `B442C0`, every expansion | worker pre-checks validity (needs `vfunc+0x10` to be read-only: RE); any invalid destination → park (DST). Destination regions themselves are written only on the main thread (`BA67A0` from `add_destination`, change handler `BA5ED0`) | CONFIRMED (`B92530`), OPEN (`vfunc+0x10`) |
| CachingAllocator (`Allocate 1551A80` / `Deallocate 1551AA0`: stats at `+0` plain add, per-size pools at `+0x38`, refill `62FDA0`, big blocks `+0x1060`); one instance shared by all A* containers (`container+0x30`) | open / closed map nodes (0x18 B) in Pop and AddOpenNode | per-thread magazines in front of the shared pools, **bounded** (refill / give back in batches under a lock); v6's SRW lock as the fallback switch | CONFIRMED (Stage B crash #1) |
| CRT heap (node-pool blocks `B54940` → `181348c54`, Region math, vectors) | path build, solution test, node-pool growth | thread-safe already; measure contention | STRONG |
| shared_ptr / weak_ptr counts (`261450` CAS, Subspace copies) | every candidate | atomic; a worker dropping the last Subspace reference only frees memory (`_Ref_count_obj` → CRT) | CONFIRMED |
| Resource-manager mutex `resource_manager+0x450` (`mtx_do_lock` 3.5 % self; callers `724860` / `7165F0` / `723C80`) | Lua resource lookups (`LuaModuleRouter`, `ScriptHost`) | not expected on the search path; a mutex anyway (safe, only contention). Step 1 counts any acquisition inside a step | HYPOTHESIS (caller names) |
| Component-request counter `62AD50` (mutex, 1.5 % incl) | entity component lookups | the same as above | HYPOTHESIS |
| Activity marker `sim+0x50` (`lock xchg` in `B50020`) | every Work | profiling only: skipped on workers | CONFIRMED |
| Engine logging | only when a category is enabled at that level | parallel off when A* logging is raised | STRONG |
| Lua: OnSolved `B4D7E0` (solved_cb `pf+0x78`), OnExhausted `B4CAB0` (`pf+0xB8`), the door filter on an FRC miss, any Lua API (80 IAT guard stubs = safety net) | step end; doors | park (SOLVED / EXHAUSTED / LUA) → main thread. **These callbacks always stay on the server thread.** About 2/3 of all callbacks are "exhausted" ones (first-5-min data: 20,432 vs 10,787 solved): cheap park points at a step end, not mid-step | CONFIRMED |
| Path building `B49600` (runs just before OnSolved) | solved steps | v7.0: park at its entry, so the path is built on the main thread; RE before moving it to workers | OPEN |
| Lua mutating a pathfinder (start / stop / restart / add / remove destination / set_source / destroy) | only the main thread (Lua) | v5 early completion (`mut_pre`): a parked target finishes its step first | CONFIRMED |
| **Our hook caches**: edge cache (index `g_ecIdx`, arena, TileData → generation table `g_ecGen` + counter, `g_ecNavMut`, a `static` verify buffer), modifier memo `g_mm`, statistics counters everywhere | server thread only today | entries immutable once published (pointer store with release order); worker inserts under a short spin lock (bump allocation + slot store); arena flush only on the main thread between rounds; generation-table inserts by CAS (the rebuild / ctor / dtor hooks run only on the main thread, since workers never rebuild); counters per thread, summed when printed; verify buffers thread-local | CONFIRMED (code read) |
| `dst_share` memo, `pf_zombie_fix`, `cube_round_fix`, `nav_ss_fix` | main-thread paths / pure / frame start | unchanged | CONFIRMED |

### Rounds (kept from v5/v6) and the one new rule
- Fork-join inside the job phase; the main thread waits or helps; T1 (mid-step parks), then T2 (handlers in batch
  order); early completion for mutators; fail-safe on any exception; batching only for scheduler-driven A* (not nested
  in ItemPathFinder).
- Park reasons: NAV (a nav write is needed), DOOR, DST, LUA, PATH / SOLVED, EXHAUSTED. NAV / DOOR / DST / LUA parks are
  mid-step: they finish their whole step on the main thread in T1, before any T2 Lua or other main-thread work.
- **New rule: hold every Subspace a rebuild drops during a flush until the flush ends** (extends `nav_ss_fix`'s hold
  from linked groups to all old subspaces, flush-scoped). Why: a parked item mid-replay holds raw copies of cached
  `sp<Subspace>` elements, and another item's T1 continuation may rebuild that tile. Serially that search would have
  seen the old subspaces too (it ran before the rebuild), and vanilla already mixes old and new subspaces of a tile
  across two Work slices; the hold makes the same mix memory-safe within a step.
- Exactness: 1 worker + stop at the first park = the serial order (Stage A3 semantics); that is the verify stage for the
  machinery. With N workers, the items of a round see the world as of the round start and are reordered only relative
  to tails (the same freedom the scheduler already has): a documented deviation, measured by in-run A/B, not bit-exact.

### Memory budget (user priority: memory first)
- Fibers: 64 KB committed / 1 MB reserved each, at most workers + 64 parked items → ≤ ~5 MB committed.
- Allocator magazines: capped per thread (e.g. ≤ 64 blocks per size class, < 1 MB per thread); give-back keeps blocks
  freed on another thread from piling up.
- Edge cache / memo: unchanged sizes (one shared cache, not one per thread). Worker thread stacks: 1 MB reserved each.
- Target: < 20 MB extra in total; the section-end runs report private bytes against the 7.2 / 8.3 GB baseline.

### CPU policy (unchanged, user decision 2026-11-16)
"CPU cores used" = 2 (exact vanilla path, no batching) / 4 / 6 / 8; Auto = the largest option ≤ physical cores − 2,
capped at 6. Parallel A* has its own minimum of 6 cores for Auto.

### Steps
1. **`astar_ro` (proposed first step; single-threaded, no behaviour change):** the worker-path accessors, run on the
   server thread inside A* steps, with verify mode and a would-park census. Details below.
2. Thread-safe shared pieces: allocator magazines, concurrent edge cache / memo, per-thread counters, flush-scoped
   Subspace hold.
3. Batching on top (v6 machinery without the nav lock; the step-1 accessors are the worker path, "needs main" = park):
   Stage A with 1 worker (serial order, verify), then 2 / 4 workers; in-run A/B with `ab_parallel`.
4. Shrink the parks: door FRC hits and the tracker walk on workers (after RE of `B88960`), destination validity, path
   building.
5. Section-end benchmark set (100 + 200 saves, base-game column).

### Step 1 in detail: `astar_ro` (1 = on, 2 = on + verify), A/B switch `ab_ro`
Inside an A* step on the server thread (return-address filters, like the edge cache), these engine calls get a read-only
version that either answers exactly or says "needs main". In step 1 "needs main" just calls the original, since this
*is* the main thread.

| Call | Read-only version | "Needs main" when |
|---|---|---|
| cost factor `650B40` (1 per expansion) | bounds check + sparsepp find (no one-entry cache write) → stamp → per-cell modifier read → `copysignf(f³, f)` with `f = 1 + m`; no tile → 1.0, as the original | data null (Touch would allocate) or flag 0x80 set (refresh) |
| passability `6496A0` (1 per candidate) | find → stamp → guard-bit test (`data+0x630`); not guarded → passable | tile absent (create), data null, flag 0x40 set, or a guarded cell (DOOR) |
| cross-tile visits (edge cache) | hits as today; **misses filled read-only** when every segment's tiles pass the predicate (port of the `662950` layer scan, elements copied out before the callbacks) | a segment fails the predicate (rebuild / creation needed) |
| `B45070` (modifier memo) | hits as today; misses computed read-only when the 4 tiles have data and flag 0x80 clear | otherwise |
| `B442C0` destination validity | count the destinations `B92530` would erase | any (DST) |
| allocator, OnSolved / path build / OnExhausted, Lua | not changed in step 1 | counted as park points |

- **Census (per minute and in summary.txt):** per expansion and per Work slice, how many would run entirely on a worker,
  and the first park reason per slice (NAV by cause / DOOR / DST / LUA / SOLVED / EXHAUSTED). This number decides whether
  step 3 can scale: v6 lost its gain to rounds broken by parks and lock waits. Also counted: any resource-manager mutex or
  component-counter acquisition inside a step (entry hooks on `724860` / `7165F0` / `723C80` / `62AD50` with an
  "inside a step" flag).
- **Verify mode 2:** on 1 in 64 read-only answers, also run the original right after it and compare the result, plus
  "the original wrote nothing but stamps" (TileData pointer, flags, version and tile count unchanged). Any mismatch is
  logged and switches `astar_ro` off for the session, like the other caches.
- **A/B:** `ab_seconds` + `ab_ro` alternate read-only and original accessors within one run. Expected single-thread
  effect: small but positive (fewer one-entry-cache writes, Touch and EnsureCurrent calls, no double lookups), roughly
  1–3 % of A* time.
- **Done when:** a verify run with 0 mismatches on the 100 and 200 saves, the census numbers, and an A/B with no
  slowdown. Then step 2.

### Step 1 results: verify run 20261118_050431 (100 save, 10 min, `astar_ro=2`, commit 48daaa2) [MEASURED]
- **0 mismatches** in 6.71 M verified answers (cost factor, passability, visits, modifier) and 146k checks of the tile-find
  port against the engine's FindTile; 0 asserts; `astar_ro` never switched itself off. 17.03 ticks/s (verify mode costs
  extra calls: not a speed number).
- Accessor calls answered read-only vs "needs main":

  | Call | Read-only | Needs main | Why |
  |---|---|---|---|
  | cost factor | 144.8 M | 1 | lazy refresh |
  | passability | 254.4 M | 8.78 M (3.3 %) | **all door cells** (guard bit set) |
  | cross-tile visit (cache fills, stale segments) | 28.6 M | 14k (0.05 %) | subspace rebuild (+5 create / alloc) |
  | modifier near (memo misses) | 1.71 M | 46 | tile data alloc 44, refresh 2 |

  The edge cache saw 1.45 M stale segments at lookup and 0.71 M mid-replay; nearly all of them were still read-only
  visits (the TileData had been replaced or refreshed, but nothing needed a rebuild at that moment).
- **Would-park census per A* Work slice** (first main-thread need):

  | | slices | whole slice read-only | door cell | solved | exhausted | rebuild | invalid destination | other |
  |---|---|---|---|---|---|---|---|---|
  | direct | 4.28 M | **50.9 %** | **47.9 %** | 0.94 % | 0.16 % | 0.17 % | 0 | 31 |
  | nested (item path finders) | 294k | 56.5 % | 40.1 % | 2.2 % | 1.0 % | 0.23 % | 192 | 0 |

- **No std::mutex lock inside any search step** (outside the solved / exhausted handlers): the resource-manager mutex and
  the component-request counter are not on the search path. Invalid destinations were erased only 460 times in 168 M
  checks.
- **Reading:** everything except door cells is already worker-ready: nav writes stop under 0.2 % of slices, and the
  handler parks (~1 %) sit at the end of a step. **Door cells decide the design:** with doors as parks, half of all
  slices would hand off mid-step. A door cell is 3.3 % of candidate checks, but nearly every colony search crosses a
  door. So the read-only door check (tracker walk without the `tile+0x118` counter, plus an FRC hit with no writes: RE of
  `676A60` → `693BC0` → `AD91A0` → `B88960`) moves from step 4 to the front, before step 2.

### Read-only door check (built 2026-11-18, part of `astar_ro`, not yet run) [CONFIRMED by decompile]
- **Walk** (`675500` → `67A790` → `67A810`): `tile+0x118 += 1` (plain int), list head `*(tile+0x20)`, node =
  {next +0, tracker* +0x18}; per node the tracker's entity weak_ptr (`tracker+0x28`) is locked (atomic), gone → skip; the
  visitor `676A60` skips tracker types ≠ 6 and stops at the first guard whose `693BC0(tracker, mover, point)` is false.
  Ported with an **atomic** counter (same order, same engine guard calls): thread-safe, exact.
- **Guard** `693BC0` → `AD91A0`: locks the guard weak_ptr (atomic), shape / cache present?, shape moved to the guard's
  location (a Region on the engine heap: thread-safe allocation) contains the point → cache check. Engine code, unchanged.
- **Door filter cache check `B88960`** — a hit writes nothing: entity → cached mob weak_ptr (`e+0x58/0x60`; uncached =
  `62AD50`, a mutex) → id (`432610`) → bucket list at `cache+0x60` (node: id, result +8, position +0x10..+0x20, player
  id +0x28, next +0x30) → with `door_frc` (flags 2) only the player id is compared. Writes happen only on a miss (insert,
  position update with INVALIDATE_ON_MOVE, player change, then the Lua filter).
- **Two thread-safety notes for workers:** the player-id comparison interns the entity's player string through a global
  table under a TBB spin lock (`2D12F0`, every door check: contention, not a hazard; a per-thread memo can avoid it), and
  the config `track_filter_queries` (global `0x2400140`) makes hits write: the read-only path requires it to be 0.
- `astar_ro` now answers cache hits from a port of that hit path (verified 1/64 against the engine); a miss runs the
  original check in place and counts as "door cache miss" in the census.

### Verify run with the door check: 20261118_052744 (100 save, 10 min, `astar_ro=2`, commit ab768f7) [MEASURED]
- **0 mismatches in 7.79 M verified answers** (incl. 146k door-cell passability checks and 1/64 of the 9.9 M door cache
  hits re-run through the engine; 165k tile-find port checks); 0 asserts; `astar_ro` stayed on. 17.57 ticks/s in verify
  mode (not a speed number).
- Door cells: **9.63 M answered read-only, 1,163 cache misses** (all "not cached yet": the first time an entity meets a
  door; no moved / player-changed / uncached-mob / tracking misses).
- **Would-park census per A* Work slice:**

  | | slices | whole slice read-only | solved | exhausted | rebuild | door cache miss | invalid dst | other |
  |---|---|---|---|---|---|---|---|---|
  | direct | 4.85 M | **98.4 %** | 1.3 % | 0.11 % | 0.20 % | 0.02 % | 2 | 38 |
  | nested (item path finders) | 390k | **96.1 %** | 3.5 % | 0.18 % | 0.18 % | 0.01 % | 50 | 0 |

  (was 50.9 % / 56.5 % before the door check). Still no std::mutex inside search steps.
- **Reading:** a worker can run ~98 % of A* slices from start to end without touching main-thread-only state. The
  remaining hand-offs are the solved / exhausted handlers (at a step end, Lua: they stay on the main thread anyway) and
  ~0.2 % tile rebuilds. The design premise of v7 holds. Next: the 200-save verify run, the A/B for single-thread
  speed, then step 2 (allocator magazines, concurrent caches, per-thread counters, Subspace hold, the player-id memo).

### Stage A of v7 built: `astar_parallel=2` (2026-11-18, not yet run) [CODE]
The v6 batching machinery (batch at the scheduler, fiber pool, rounds, T1 / T2 tails, early completion, fail-safe) with the
v6 nav locks replaced by the read-only accessors:
- **Worker path:** batched A* steps run on a worker fiber and use the `astar_ro` accessors (cost factor, passability with
  the read-only door walk, edge cache with read-only fills, modifier memo). "Needs main" **parks** the fiber
  (`MIG_NAV`, door cache miss `MIG_DOOR`, invalid front destination `MIG_DST`); the original engine call then runs on the
  main thread in T1. The solved / exhausted handlers and **path building `B49600`** are step-end migration points.
- **Tripwires instead of locks:** FindTile, GetOrCreateTile, Touch, EnsureCurrent and the tracker walk are hooked behind
  the round gate; a worker that reaches one outside the accessors parks (`MIG_TRIP`, counted per site in summary.txt).
  Expected count: ~0. Any Lua API call on a worker parks too (the 80 IAT guard stubs, `MIG_LUA`).
- **Thread state that survives a park:** the door walk depth / miss count live in the batch item (`PItem::roDoor`), not
  in thread-locals (a parked fiber resumes on the main thread).
- **Our caches made concurrent:** edge-cache inserts and fill-time generation slots under one lock (`g_ecInsLock`), the
  slot pointer published last, arena flush never on a worker (it skips storing instead); generation table read p-then-g /
  written g-then-p (a torn read can only fail a validation); modifier memo slots behind a per-slot seqlock (busy slot =
  miss / no store). Verify modes compare with the originals only off the workers.
- **Destroyed-pathfinder fix kept:** its hooks own start / add_destination / destroy, so they call the early-completion
  check (`mut_pre`) themselves; the stub installer skips those three sites.
- **Limits (Stage A):** 1 executor (`astar_workers` capped at 1, main helps off): with several mid-step parks in one round,
  one item's T1 continuation could rebuild a tile whose subspaces another parked item holds raw copies of; the
  flush-scoped Subspace hold comes before Stage B. With 1 worker and stop-at-first-park the order is the serial one.
  The ro census (solved / exhausted first-need) is off in this mode: those sites are migration points.
- **Next:** inline run (`astar_workers=0`: same fibers and parks, no thread handoff) and a 1-worker run, both hands-off on
  the 100 save: 0 asserts / exceptions, tripwire counts, parks by reason, A* ms per tick vs serial. Then Stage B.

### Stage B pieces built (2026-11-18, not yet run) [CODE]
The one-executor cap is lifted (`astar_workers` 2..8, `astar_main_helps`); 1 worker stays the default and the first test.
- **Flush-scoped Subspace hold:** while a flush runs, a TileData rebuild / destruction (main thread, T1 / T2) takes a +1
  hold on every old subspace nav_ss_fix does not already hold (the unlinked ones); released when the flush ends. Raw
  `sp<Subspace>` copies held by a parked search stay valid.
- **Read-only visits scan first, then call back on copies** (as the edge-cache replay does), so a callback that parks can
  never resume into a freed layer vector.
- **Allocator magazines:** per executor, up to 4 (allocator, size) classes x 64 blocks for the pooled sizes (< 0x200 B),
  refilled / drained 32 at a time under the shared lock; all drained back into the pools at the end of each flush
  (nothing is kept between flushes; < 130 KB per executor while a flush runs).
- **Player-id memo:** per thread, 16 slots keyed by (entity, player string bytes <= 32): the door cache's player check
  no longer takes the engine's global intern spin lock on a hit (verify 1/64 in mode 2).
- **Hot statistics per thread:** executors count into a thread-local block, folded into the shared totals once per round;
  edge-cache stamps are written only when they differ (as everywhere else): no shared cache-line writes per expansion.
- **Activity marker:** the main thread restores `Simulation+0x1438+0x50` after each round and at the flush end (concurrent
  A* Work save / restore pairs could leave the value 10 behind).
- Heap verify mode (shared copy buffer) and every other verify mode run off the workers only.
- **Test order:** inline (`astar_workers=0`), 1 worker, then 2 and 4 workers on the 100 save; affinity-limited runs for the
  "CPU cores used" setting afterwards.

### "CPU cores used" built (2026-11-18): `astar_cores` [CODE + offline check]
- `astar_cores` = 2 / 4 / 6 / 8 (total cores the game uses: server + render + workers; 2 = no parallel A*, the normal code
  path without batching), 0 = **Auto** = the largest option <= physical cores - 2, capped at 6. -1 (current default) =
  `astar_workers` decides, for tests. Only with `astar_parallel=2`.
- Physical cores are counted among the logical processors the process may use (group 0 affinity), so affinity-limited
  benchmarks see a smaller CPU. bench_run sets the affinity about a second after launch, so Auto is re-checked at the
  first flush (the save load takes ~2 min); it can lower the worker count then (extra threads stay idle) or switch
  batching off for the session, never raise it.
- Offline check (stand-alone copy of the two functions): this PC = 8 physical / 16 logical -> Auto 6 (4 workers); affinity
  0xF (2 cores) -> 2 (off); Auto by physical cores: 2-5 -> 2, 6-7 -> 4, 8+ -> 6; explicit 3 -> 2, 5 -> 4, 7 -> 6, 9+ -> 8.
- A per-minute "parallel A*" pair of lines in hook.log (batches, rounds, flush / parallel / tail time, worker busy, parks by
  reason, tripwires, early completions, allocator lock and magazine counts, fibers) shows a test run's state live.

### First v7 runs (2026-11-18, 100 save, 5 min each, `astar_ro=1`) [MEASURED]
| | inline (`astar_workers=0`, run 20261118_060703) | 1 worker (run 20261118_061600) |
|---|---|---|
| asserts / caught exceptions / fail-safe | 0 / 0 / no | 0 / 0 / no |
| batched searches | 2.96 M (avg batch 14.5) | 3.07 M (avg 18.1) |
| ticks/s | 17.27 | 17.22 |
| A* ms per tick: flush (parallel + tails) + direct | 22.3 (17.7 + 4.6) + 2.8 | 22.7 (18.2 + 4.4) + 3.3 |
| worker busy vs parallel phase | - | 102.2 s of 103.0 s (hand-off overhead < 1 %) |
| parks (whole run) | path build 36.4k, nav write 3.6k, exhausted 2.5k, tripwire 1.9k, door miss 621 | path build 37.9k, nav write 4.7k, exhausted 2.9k, tripwire 1.8k, door miss 772 |

- **The machinery is correct in both modes:** no failure in ~6 M batched searches; early completions 0 (no Lua touched a parked search).
- Mid-step parks (nav write + door miss + tripwire) are ~0.2 % of searches; path build (= solved, step end) ~1.2 %.
- **All tripwire hits had one source** (tracer, run 061600): GetOrCreateTile from NavGrid::SubspaceAt `0x652A00` <
  `0x650690` < source lookup `0xB953B0` < search restart `0xB4B040` < step `0xB500D0`. Fixed: a read-only SubspaceAt for
  workers (same "nothing to rebuild" test as the read-only visit), gated to parallel rounds.
- A* time per tick (~25 ms) is above the best 15-min normal run (20.1 ms) but these are single 5-min windows right after
  load (the 15-min profile run had 23.6 ms): the multi-worker runs therefore use the in-run A/B (`ab_parallel`, 30 s
  blocks) to compare parallel and normal periods within one run.

### 2 workers, in-run A/B (run 20261118_062600, 100 save, 5 min, `ab_parallel` 30 s blocks) [MEASURED]
- 0 asserts / exceptions, **0 tripwire hits** (read-only SubspaceAt: 880 answered, 11 parked).
- **No significant difference:** parallel 17.70 vs normal 17.75 ticks/s; server busy -0.43 +- 2.2 ms per tick (6 pairs).
- Per tick in the parallel periods: direct A* 3.4 ms + parallel phase ~11 ms + main-thread tails ~6.5 ms, against 23.4 ms
  of serial A* in the normal periods. The workers did overlap (49.9 s of worker time in 27.2 s of parallel phase) and
  per-search cost on a worker equals serial (~33 us), so contention is not the problem.
- **The problem is batch size:** average 8.9 searches per batch, ~70 rounds per tick. The scheduler revisits a pathfinder
  after ~9 others, which ended the batch every time; each round costs a hand-off. Allocator: 2.39 M lock takes (13 %
  contended) for 1.76 M magazine refills - real demand (closed / open map nodes are freed later, mostly on main).
- **Change:** up to 3 more slices of the same pathfinder are merged into its batch item (run back to back on the same
  fiber, each after an active / enabled check; dropped once the item has moved to the main thread - the scheduler calls
  that pathfinder again later).
- **Re-run with up to 4 slices per item (run 20261118_063629):** A* job time -2.4 ms per tick in the parallel periods,
  server busy -2.05 +- 3.3 ms (6 pairs, not significant), 17.66 vs 17.48 ticks/s. But batches still ~72 per tick: 190k of
  192k batches ended with a carry. **Why [CONFIRMED by decompile]:** `FairTaskScheduler::RunOne 0xB733E0` takes the next
  entity from 8 priority buckets (current / next sets swapped when empty) and calls its Work **up to priority times in a
  row** (`GetPriority 0xB31380`, clamped 1..8), then pushes it into the next set. So a pathfinder arrives up to 8 times
  back to back; the merge cap is now 8 slices (and only the meaningful Work arguments, budget int + flag byte, must match).
  A batch then ends only when the round-robin comes back to an entity.
- **Re-run with up to 8 slices (run 20261118_064554):** batches 24.6k (was 171k; avg 17 searches x ~4 slices), parallelism
  1.88 (53.1 s worker time in 28.3 s), 0 errors / tripwires. A/B still not significant (busy +0.2 +- 8.5 ms, a noisy
  window) but the parallel periods had **+3.7 ms idle per tick** and slightly fewer ticks/s: big batches flushed past the
  job-phase deadline, so some frames overran while others idled. **Deadline-aware batching [CONFIRMED by decompile]:** the
  job loop `0x77B4B0` compares `Simulation+0x1308` with the engine clock `0x7A5AC0` (QPC, or timeGetTime ms when the
  byte at `0x262A4D1` is set) after every RunOne. The hook now keeps an EMA of flush wall time per slice and requests a
  flush at the next RunOne as soon as the batch's predicted flush would reach that deadline.

### 2 workers + deadline-aware batching, 10-min in-run A/B (run 20261118_071332) [MEASURED] - and what it means
- 0 asserts / exceptions / tripwires; 754k batched searches + 2.86 M merged slices; parallelism 1.78 (103 s worker time
  in 57.8 s parallel phase); 8.5k deadline flushes; flush time per slice 41 us.
- **A/B (11 pairs): no significant difference** in ticks/s (18.07 vs 18.31) or busy (+1.0 +- 4.6 ms per tick). But the
  split moved: **job phase -2.0 ms per tick, Lua update +2.35 ms per tick** in the parallel periods.
- **Why ticks/s cannot follow A* speed directly [CONFIRMED by decompile]:** the game loop (`0x777420` / `0x76BCE0`) ends
  every iteration with "idle until the deadline" and then sets the next deadline `Simulation+0x1308 = now +
  Simulation+0x1318` (the 50 ms frame). The job phase runs **until that deadline** (or until the queue is empty). So
  the jobs only fill what the Lua tick leaves of the 50 ms, and the work after them (traces, sending) is what pushes a
  frame past 50 ms (~55 ms = ~18 ticks/s). Faster A* therefore buys **more pathfinding per frame** (hearthlings get
  their paths sooner and the AI does more: Lua +2.35 ms), not shorter frames - unless the job queue runs empty before
  the deadline, which leaves idle time inside the frame.
- **Next measurement (built, not yet run):** at every job-phase end, whether it reached the deadline or ended early (and
  by how much), per A/B mode. If nearly every phase reaches the deadline, the speed lever is the frame budget itself,
  e.g. ending the job phase a few ms before the deadline when parallel A* gives the same pathfinding in less time - a
  gameplay-pacing change to agree with the user first.

### 4 workers: crash, cause and fix (run 20261118_074912) [MEASURED / CODE]
- Before the crash (7 pairs): no significant difference; idle per tick 7.4 (parallel) vs 8.5 ms (normal), Lua update
  +2.4 ms per tick in the parallel periods again. Job phases reaching the deadline: 67 % (parallel, avg 2.7 ms past) vs
  76-86 % (normal, **avg 7.4-8.9 ms past**).
- **Crash at 07:58:36:** 134 AI `CHECK failed` (execution_frame.cpp:2174, a placement task), then the game went down.
  Cause: the v5 "early completion". When Lua (another search's solved / exhausted callback) mutated a pathfinder parked
  at its own handler (4 times: 3 remove_destination, 1 add_destination), the hook finished that parked step right
  there - running its Lua callback nested inside the first callback's Lua. The AI execution frames do not allow that.
  The 2-worker runs had 1-2 such completions and survived by luck.
- **Fix:** a parked step that a mutation targets is **abandoned** instead: `park()` throws `AbortStep` when the item
  resumes, the C++ unwind runs every destructor up to `run_item_seh` (not a failure, no fail-safe), nothing reaches Lua,
  then the mutation applies between steps and the scheduler runs the pathfinder again later. Serially, the mutation
  comes before that step, so this is the serial-equivalent order. The read-only door walk got an RAII guard (walk counter
  and tracker reference released during the unwind). Lua-guard parks (assembly stub without unwind data) keep the old
  completion (none seen in any run).

### Separate, single-threaded: `job_deadline_guard` (built 2026-11-18, not yet run)
The normal job loop overshoots its 50 ms deadline by 7-9 ms in most frames: it checks the deadline only between RunOne
calls, and RunOne runs an entity's Work up to 8 times. With the guard, a scheduler-driven A* slice is skipped once the
deadline has passed; the loop's next check ends the phase and the pathfinder continues next frame. A pacing change (less
pathfinding per frame, shorter frames): off by default, in-run A/B with `ab_jobguard`.

### 4 workers with the abandon fix (run 20261118_082043, 10-min A/B, 11 pairs) [MEASURED]
- **No crash, 0 CHECK failures, 0 asserts.** 3 parked steps were abandoned (each would have been a nested completion
  before). 18.32 ticks/s. (A CEF test session used up to ~1 core in short bursts 08:22-08:29.)
- A/B: no significant difference (18.16 vs 18.46 ticks/s, busy +0.7 +- 4.1 ms); job phase -2.5 ms, Lua update +2.8 ms per
  tick in the parallel periods - the same trade as with 2 workers.
- **Frame anatomy** (ticked iterations, ms after the iteration start; both modes alike): iteration length ~47.5 ms; job
  deadline at ~48.5 ms, the second loop deadline (+0x1310) at ~49.9 ms; tick (Lua update) ends at ~17-20, **jobs at ~39.7
  on average** (45 % of job phases end early, ~29 ms before the deadline; the rest reach it, 3.5-5.1 ms past), then
  traces (+3.7 ms), real-time timers (+1 ms), and the **GC step fills the rest up to the +0x1310 deadline** (~47.5 on
  average). So frames run long only when the job phase reaches its deadline: overshoot + ~4.7 ms of traces / timers.
- Consequence: `job_deadline_guard` (no overshoot) plus a trim of ~5 ms (`job_budget_trim_ms`, built) would keep those
  frames at ~50 ms; the GC step then gets less spare time in them. Both are pacing changes (less job time per frame),
  which parallel A* can pay back.

### Plain "on" runs (2026-11-18, 100 save, 15 min each, no A/B; `astar_shrink` default on) [MEASURED]
| | ticks/s | frames > 66 ms | Lua updates >= 100 ms | private MB at 5 / 10 / 15 min | asserts / CHECKs |
|---|---|---|---|---|---|
| Base game | 15.31 | | | | |
| best_100 (20261118_034913, serial A*, no pacing) | 17.90 | 3.8 % | 92 | 6500 / 6972 / 7128 | 0 / 0 |
| **par7pace_100** (20261118_085341): `astar_parallel=2`, 4 workers, `job_deadline_guard=1`, `job_budget_trim_ms=5` | **19.13** | 2.6 % | 55 | 6786 / 7008 / 7175 | 0 / 0 |
| **pace_100** (20261118_091220): `job_deadline_guard=1`, `job_budget_trim_ms=5` only (serial A*) | **19.29** | **2.2 %** | **42** | 6775 / 7066 / 7168 | 0 / 0 |

- **The gain comes from the pacing switches, not from the workers.** Both runs: +7-8 % over best_100, +25-26 % over the base
  game. The difference between them (0.16 ticks/s) is inside run noise (+-4 %), but pacing-only is ahead on every column.
- Both runs are at the frame cap: the server idles 6.5-6.8 ms per tick (20 ticks/s = 50 ms per tick; the rest is spikes).
  Server work per tick is the same (44.0 ms). Parallel A* moved it around: jobs 20.5 -> 18.9 ms, Lua update 12.6 -> 13.7 ms.
- **A* demand is elastic.** With 4 workers the engine did ~20-25 % more searching in the same time (ClearNodes by caller
  over the whole run: restart 217k vs 180k, OnExhausted 158k vs 127k). These count search *ends* (solved, cancelled,
  failed: `re_astar_waste.md` 1.3), not failures: searches finish in fewer frames, the AI moves on sooner and starts more
  of them, and handling the results costs Lua time. (Corrected 2026-11-18: an earlier version of this line called them
  retries of failed searches; real failures are ~11 % of A* work, `perf_astar_findings.md`.)
- Parallel run details: 0 tripwires, 16 abandoned steps (as designed), 0 failures; flush 12.4 ms/tick = parallel 7.1 +
  main-thread tails 5.3 (path build parks ~7 per tick, handler Lua). Frame anatomy: iteration 44.5 ms, jobs end at 36.5 ms;
  pacing-only: 44.4 ms, jobs end at 36.9 ms. Job phases that reached the deadline: 7.0 % (parallel) / 4.4 % (pacing).
- Memory: no difference beyond noise (7.1-7.2 GB at 15 min in all three).
- Caveat (pace_100): another chat compiled a hook build at idle priority at 09:29:47-53, in the last seconds of the
  measure window (the run's final hook.log line is 09:29:47), so a few-second blip at most.
- Run 3 (the better one, pacing-only, on the 200 save vs memon_200 16.83 / base 12.71) is folded into the combined-build
  test (after the CEF upgrade is finished), together with the overlap gate: pacing only vs 4 workers + pacing, 200 save.

## Design v8 (proposal, 2026-11-18): A* overlap with the rest of the frame - NOT BUILT, needs the user's OK
**Goal.** In v7 the workers search only inside the job phase and the server thread waits for them (run 1: 7.1 ms/tick of
waiting). Overlap: workers keep searching while the server thread runs the next frame's tick (Lua update, physics),
traces and GC, so frame time tends to max(server work, A*) instead of the sum.

### What runs where
| Thread | Work |
|---|---|
| server | the frame order is unchanged (messages, tick = game timers + Lua update + physics upkeep, jobs, traces, real timers, GC, idle). In the job phase it also consumes run-ahead results (below) and runs every main-thread part of a search (Lua callbacks, path build, nav writes) |
| workers | "run-ahead" A* slices of scheduler-driven pathfinders, read-only on shared state exactly as in v7 |

**Run-ahead credits (keep the scheduler's choice and the callback order).** The scheduler still decides which pathfinder
runs and how often. After the job phase has given a pathfinder its slices, its *next* slice is queued for the workers,
which run it during the following tick / traces / GC. In the next job phase, the scheduler's call for that pathfinder
consumes the finished slice (returns at once). A slice that parked (solved / exhausted handler, path build, mid-step
park) resumes right there on the server thread. So Lua callbacks still fire inside the job phase in scheduler order,
like vanilla and v7, and each pathfinder still gets one slice per scheduler call (same search budget per frame).
Deviation: a run-ahead slice sees the world during the tick (partly updated) instead of after it.

### Conflicts and how each is handled
| Conflict | Handling |
|---|---|
| Lua reached mid-step (door filter misses; Stage A2: 7,826 Lua parks in 2 min before `door_frc`) | park as in v7; a parked run-ahead item is *pinned* and resumes on the server thread when the job phase consumes it |
| Lua callbacks (`solved_cb`, exhausted cb), path build | park at the handler; run at consumption (job phase, scheduler order) = vanilla's place. No new deferral queue needed |
| `enabled_` / `restart_search_` changed by Lua while a slice runs (A2's `a_star_path_finder.cpp:932` CHECK) | the mutator hooks (all 7 exist) **wait** for an in-flight slice to end (one slice, ~50-160 us); a pinned mid-step item is first run on the server thread to its step-end park, then **abandoned** there (`AbortStep`, exists; the O1 RE below shows add / remove / dst-changed don't always restart the search); the destination change handler `BA5ED0` is gated at its entry; a worker re-checks status + `enabled_` before every slice (v4 rule) |
| Tile table insert / erase on the server thread (sparsepp insert can rehash; eviction `661A70` runs in physics upkeep) | inserts: exclusive gate: stop the workers at their next slice boundary, do the write, resume (or a grid seqlock around `ro_find` if the census shows it is frequent); eviction: the whole call is deferred to the join point (O1) |
| Nav memory freed by the server thread (eviction, subspace rebuild frees old layer vectors, TileData destruction) | **deferred frees**: held until the next join point (job phase, no worker running, pinned items resumed). Extends v7's flush-scoped Subspace hold; costs one frame of freed nav memory |
| In-place nav rewrites (flags `td+8`, 512 B bitsets, version `td+0xC`, dirty byte; tracker lists on door tiles) | our own striped sequence counters per TileData, bumped by hooks around every server-thread writer (the engine's flag / version order is not enough: two refreshers clear the flag first, O1); the read-only accessor checks its stripe before and after a read and parks / retries on any change; tracker lists: a striped per-tile lock shared by the server-thread tracker add/remove `679140` and the worker's door walk |
| Entities read by a search (destination validity, door FRC mob, source) torn down during the tick | entity destruction = exclusive gate (rare); weak->shared locks are atomic already |
| Our caches (edge cache, modifier memo), CachingAllocator | inserts are concurrent already; arena flush / generation upkeep move to the join point; the allocator stays in locked mode for the whole frame |

Rejected: a per-frame snapshot of the nav grid (hundreds of MB on these saves, against "memory first", plus copy time) and
copy-on-write tiles (every engine writer would have to copy).

### Expected gain [ESTIMATE]
- **100 save: about zero in ticks/s.** pace_100 already idles 6.5 ms per tick at the 20 ticks/s cap, and the 4-worker run
  showed the saved job time turning into more searching (+20-25 % search ends) and more Lua, not into ticks.
- **200 save:** no idle time (memon_200: server work 57.6 ms/tick, A* ~20 ms of it). If the overlap takes ~7 ms/tick of
  A* off the server thread and the extra searching eats part of it (as on the 100 save): +5-10 % over the v7 number, which
  run 3 has yet to measure. The ceiling is the 20 ticks/s cap (~19-19.5 with spikes).
- Not counted in ticks/s: paths come back sooner (searches finish in fewer frames).

### Risks
- A server-thread writer we missed -> use-after-free that shows only after long play. Mitigation: census first,
  exclusive gate for anything unclassified, verify mode with tripwires, off by default.
- Searches see a half-updated world (a path through a cell blocked this tick); vanilla re-paths when a path is blocked.
- CPU contention: workers searching during the Lua update can slow the server thread (shared cache / memory bandwidth).
- The largest piece of section 3 so far: four RE items and three stages.

### Step plan
- **O0 census** (no behaviour change, 1 run): per frame phase outside the job phase, count server-thread calls of tile
  create / evict, TileData create / destroy, rebuilds, refreshers, tracker add / remove, pathfinder mutators and Lua reads,
  entity destroys; plus the run-ahead supply (slices per frame and their length). Decides gate vs seqlock per writer.
- **O1 RE**: mutators, refresher write order, eviction and the rebuild **done offline** (results in the next
  subsection). Still open: entity teardown vs component reads (covered meanwhile by the conservative gate rule there).
- **O2 pipelined job phase** (first real overlap, smallest write surface): the server thread keeps running the non-A*
  jobs (item finders, nested A*, spatial cache, topology: ~4-6 ms/tick) while the workers run a batch, instead of
  waiting. Writers = job code only (no Lua update, no movement, no eviction).
- **O3** run-ahead into traces / real timers / GC. **O4** run-ahead into the tick (seqlocks, tracker locks, deferred
  eviction). Each stage is a switch value (`astar_overlap=1/2/3`), off by default, checked with plain 15-min runs on both
  saves with a base-game column.
- **Gate before O2 (user decision 2026-11-18: nothing of v8 is built, census included, until this gate is measured):** run 3 (pacing-only on the 200 save) and the same with 4 workers. If the workers don't beat pacing
  on the 200 save either, the overlap (more of the same parallelism) is unlikely to show in ticks/s.

### O1 reverse engineering, offline (2026-11-18, from the decompile; no game runs) [CONFIRMED by decompile]
**Which mutators reset the search** (decides when a pinned run-ahead item may simply be abandoned):
| Mutator | What it does to the search | Abandon a pinned mid-step item? |
|---|---|---|
| `restart` `B4BF60` | if enabled and no restart pending: `restart_search_` (`pf+0x14D`) = 1; the reset happens at the next Work | yes |
| `start` `B4F760` | `enabled_` (`pf+0x14E`) = 1, status active | yes (a pinned item is enabled already; nothing to lose) |
| `destroy` (Lua) `E39070` | stop `B4FB90`, then release | yes |
| `add_destination` `B39070` | adds the destination, then `OnDstChanged` | **no**, see below |
| `OnDstChanged` `B477C0` | if enabled: status active; then a restart **only if** the search was exhausted (`pf+0x138`) or the new world region intersects the explored bounds (`pf+0x1B8`, `pf+0x1F0` set); otherwise the search **continues** with the new destination set | **no** |
| `remove_destination` `B4AA20` -> `RemoveDstInternal` `B49B90` | erases the destination; with none left it marks the search exhausted **synchronously** (`B4CAB0` = the exhausted Lua callback, nested in the Lua caller, as in vanilla) and sets `pf+0x14F` | **no** |

Consequence for v8: v7 abandons only items parked at a handler (T2: the step has finished, 16 per 15-min run, 0 CHECKs);
it never needs to abandon a mid-step item, because T1 continuations finish before any Lua runs. In the overlap, Lua runs
while items are pinned mid-step. Rule: a mutator that targets a pinned mid-step item first runs that item's continuation
on the server thread **up to its step-end park** (handler / path build), then abandons it there (the proven T2 case),
then applies. Abandoning in the middle of an expansion would lose the popped node's remaining neighbours (a wrong
"exhausted" or a longer path) when the search continues (add / remove / dst-changed don't always restart it).
Residual risk: such a continuation can run a door filter (Lua) nested in the mutator's Lua call; filters are pure checks
(vanilla nests C++ -> Lua the same way), but it is new.

**The destination change handler** `BA5ED0` rebuilds the Dst's world region (`BA67A0`, in place) *before* it calls
`OnDstChanged`, so the overlap gate must sit on `BA5ED0`'s entry, not only on the `OnDstChanged` mutator hook.

**Tile refreshers: the engine's own flag / version order is not a usable seqlock.** All four bump the version `td+0xC`
from the global counter `0x26281B8` after the rewrite, but:
| Refresher | Order |
|---|---|
| collision set 0 `6739C0` (flag bit 0) | zero 512 B, walk the trackers, bump version, **clear the flag last** |
| collision set 2 `673890` (flag bit 2) | the same: flag cleared last |
| guards `6764F0` (flag 0x40) | **clear the flag first**, rewrite, bump version |
| modifiers `676600` (flag 0x80) | **clear the flag first**, clear 4 KB + rewrite, bump version |

For the last two a worker can see "flag clear, version unchanged" before and after reading a half-rewritten tile. So v8
uses **its own striped sequence counters** (keyed by the TileData address): hooks around every server-thread writer of a
tile (the four refreshers, EnsureCurrent rebuilds, tracker add / remove `679140`, tile eviction) make the stripe odd while
writing and even after; a worker reads the stripe before and after each tile read and parks / retries on any change.
The writers are already hooked or hookable at known addresses; cost on the server thread: two atomic increments per write.

**Tile eviction `661A70`** (physics upkeep, in the tick): moves the LRU clock (`grid+0x1E4`), frees the TileData of tiles
whose stamp is older (`67A000`), and uses the grid's iterator cache (`grid+0x1D8`). It is housekeeping only, so v8
**defers the whole call** to the join point while workers or pinned items exist: exact, and tiles live one frame longer.
That also keeps the LRU clock constant while workers stamp tiles (the v7 assumption "constant within a job phase").

**Updated O-plan consequences:** O2 (pipelined job phase) needs the stripe counters only for writers that job code
reaches (nested A* in ItemPathFinder: rebuilds and refreshers; topology); O4 adds the tick's writers (tracker add / remove
from movement, eviction deferral, `BA5ED0` gate). The census (O0) still decides whether tracker add / remove is frequent
enough to need the stripe lock on the door walk or just the counters.

**Subspace rebuild `676740` -> `670D50`** (server thread only): computes into **global scratch buffers** (`0x2628200`,
0x200 B, zeroed per call; `0x2627300`), then rebuilds the 16 layer vectors at `td+0x848`, freeing the old vector buffers
through the CRT and dropping the old `sp<Subspace>` references. Deferring those CRT frees would mean intercepting the
CRT for specific buffers, so v8 does not defer them. Instead, one uniform rule covers rebuilds, tile inserts, entity
destruction and the destination change handler:
- **Before any gated server-thread write, finish every pinned mid-step item to its step-end park** (on the server
  thread, no Lua callbacks: those park at the step end), **and stop the workers at their next slice boundary**; then
  write; then resume the workers. The write then sees exactly the state a serial engine would (no search mid-step).
- Mid-step pins are rare (v7 run 1: ~13 per second: nav write 10.6k, door miss 1.4k in 15 min), so finishing them
  costs the server thread a few slices per second. The census (O0) gives the gated-write rate; if gates come more
  often than every few ms, the overlap window is too fragmented to pay, and that stage is dropped.

### Gate result: 4 workers on the combined build, 200 save (2026-11-18) [MEASURED] - v8 stays parked
Measured by the memory-section chat on the merged main (all merged switches on, `ui_host=1`, 15 min):
| Run | ticks/s | frames > 66 ms | Lua updates >= 100 ms | A* direct ms/tick | tick ms | Lua update ms |
|---|---|---|---|---|---|---|
| Base game | 12.71 | 16.1 % | 202 | | | |
| final_speed_200 (20261118_123634), serial A* | **18.0** | **4.0 %** | **185** | 18.7 | 21.9 | 16.8 |
| final_gate_200 (20261118_125708), + `astar_parallel=2, astar_ro=1, astar_workers=4` | 17.81 | 6.1 % | 218 | 9.2 | 24.0 | 18.3 |

- **The gate fails: the workers don't beat single-threaded A* on the 200 save either.** Safety was clean (0 asserts,
  0 failed exceptions, parallel never disabled). A CEF build during minutes 1-2 cost the gate run at most ~0.1 ticks/s.
- The A* time on the server thread halved (18.7 -> 9.2 ms/tick), and the tick grew by about as much (+2.1 ms, Lua +1.5).
  Not allocator contention: the allocator lock is gated to parallel rounds (`g_allocGate`), while the server thread waits,
  so its 18 % contention only slows the workers. It is the same elastic demand as on the 100 save: more searching per
  frame, then more AI work handling the results.
- Consequence: **Design v8 (overlap) is not built**, and `astar_parallel` stays off by default. Cutting A* waste is no
  shortcut either: the engine-side waste designs cap out at ~10 % of A* work (`perf_astar_findings.md`, measured
  2026-11-17), and A* time is not what sets the frame length on these saves. What does is the tick (Lua update + physics)
  and the traces; further multithreading has to target native work there (survey 2026-11-18, below).

### What else could run on other cores: survey (2026-11-18, offline, existing profiles) [CONFIRMED / ESTIMATE as marked]
Sources: native profiles 20261118_032204 (100 save, current fixes) and 20261117_153240 (200 save, older build), frame
anatomy of the combined run 20261118_123634 (200 save, 18.0 ticks/s).
- **On the 200 save the job phase is deadline-bound** [CONFIRMED]: the 5 ms trim ended 15,201 of 16,496 job phases.
  Phase ends (ms after the iteration start): tick 22.4, jobs 45.6, traces 50.0, real-time timers 51.2, GC 51.7; job
  deadline 48.3. So **anything saved before the job deadline only becomes more job time** (what happened to parallel A*);
  the frame length is set by the job deadline minus the trim, plus the Lua work after it (traces 4.3 ms, timers 1.3 ms).
  About half the gap to 20 ticks/s is frames >= 75 ms, i.e. Lua AI spikes (60-67 % of slow-iteration samples are under
  the Lua pcall; no native function above 1-2 % there) [ESTIMATE from the frame histogram].
- Candidates (inclusive share of the server thread, 100 / 200 save):
| Candidate | Share | Phase | Lua? | Verdict |
|---|---|---|---|---|
| Sensor contents update `662030` -> `683C50` (~236 updates per tick, movement-driven) | 2.5 / 5.6 % | physics (end of tick) | no (filter `654C90` -> `64FA00` is native) | **the one good native candidate**: parallel read-only scan, apply the dm::Map diffs serially in list order; ~2.5 ms/tick on the 200 save [ESTIMATE] |
| Client send `780A50` -> `519070` | 2.3 / 2.4 % | frame start | yes (DataStore `_sv` encoder ~1.3 of it) | no; make it cheaper single-threaded |
| Sync transform traces `5FE030` | 6.5 / 7.1 % | tick (every MoveTo) | unknown | subscribers to find first |
| Destination rebuild `BA67A0` | 2.9 % now (14.6 % before the fixes) | tick, inside Lua `add_destination` | caller needs the result | no (already cut by `cube_round_fix` + `dst_share`) |
| Item finders, SpatialCacheFiller | ~3 / ~1-4 % | jobs | yes (filters, Lua pushes) | no |
| TopologyService | 0.27 ms/tick | jobs | no | possible, not worth it |
| Lua GC `C74010` | 4.0 / 2.2 % | after the deadline | is Lua | no (Lua 5.1 GC, luabind finalizers) |
| Resource-manager lock `mtx_do_lock` | 3.5 / 3.4 % self (waiting) | tick, Lua resource lookups | from Lua | a lookup cache, not threads |
- **Consequence: threading only pays when it is paired with a shorter job budget.** Workers (A* or the sensor scan) can
  do the same work per tick in less server time; only a larger `job_budget_trim_ms` turns that into shorter frames.
  Without workers, a larger trim alone also shortens frames but gives pathfinding less time per tick (searches take more
  ticks). Next experiment (config only, no code; needs the user's OK and the game slot): 200 save, single-thread with the
  trim raised to ~7-8 ms, and 4 A* workers with the trim raised enough to keep A* work per tick at the single-thread
  level; report ticks/s, A* work per tick and search ends per tick next to final_speed_200 and the base game.
- Not a target (measured 2026-11-17, `perf_astar_findings.md`): A* waste. Engine-side designs cap out at ~10 % of A*
  work; cancelled / destroyed searches (24 %) are Lua behaviour (roadmap section 2).

### Job-budget experiment: trim 8 ms, single thread vs 4 workers (2026-11-18, 200 save, 15 min each) [MEASURED]
User OK "Yes, run it". Main 48af08d (stonehearth_expanded_aifix + stonehearth_expanded_tracefix built into stonehearth.smod; the dev copies the runner
deploys log "already loaded (baked copy), this copy does nothing"). Same switches as final_speed_200 except
`job_budget_trim_ms=8` (was 5). Same fix state in all three runs: aifix ai_position_check / ipf_lease_index /
task_listen_index applied and running; tracefix grid_trace stood down ("FilteredTrace is not the stock one") in all of them.
| 200 save | ticks/s | frames > 66 ms | Lua updates >= 100 ms | frames >= 50 ms | private MB at 5 / 10 / 15 min | asserts |
|---|---|---|---|---|---|---|
| Base game | 12.71 | 16.1 % | 202 | | | |
| final_speed_200 (20261118_123634): trim 5, single thread | 18.0 | 4.0 % | 185 | 5,757 | 7823 / 8091 / 8348 | 0 |
| final_gate_200 (20261118_125708): trim 5, 4 workers | 17.81 | 6.1 % | 218 | 10,078 | 7944 / 8202 / 8450 | 0 |
| **jb8_200** (20261118_164606): trim 8, single thread | **18.93** | **3.7 %** | **120** | **1,622** | 7798 / 8059 / 8171 | 0 |
| jb8w4_200 (20261118_170245): trim 8, 4 workers | 18.71 | 5.2 % | 140 | 2,897 | 7774 / 8133 / 8277 | 0 |

Per tick (ms) and search ends over the run (ClearNodes, all callers):
| | tick | Lua update | jobs | A* on the server thread | traces | physics | server busy | search ends |
|---|---|---|---|---|---|---|---|---|
| final_speed_200 | 21.93 | 16.81 | 24.08 | 18.7 | 4.31 | 4.73 | 52.4 | 583k |
| final_gate_200 | 24.04 | 18.33 | 21.83 | 9.2 | 5.45 | 5.33 | 53.4 | 617k |
| jb8_200 | 19.94 | 15.06 | 22.16 | 17.35 | 4.45 | 4.56 | 48.9 | 592k |
| jb8w4_200 | 21.93 | 17.08 | 19.49 | 6.75 | 5.05 | 4.47 | 49.3 | 748k |

- **The larger trim is the win: +5.2 % ticks/s single-thread** (18.0 -> 18.93; run noise ~+-4 %, but every column moved the
  same way): frames >= 50 ms down to 28 %, Lua spikes 185 -> 120, ~180 MB less at 15 min. Searches did not suffer: the
  same number of search ends in the run (592k vs 583k) with 5 % more ticks, A* 17.4 ms/tick.
- **The workers still do not pay**, even with the trim: 18.71 vs 18.93. A* on the server thread dropped to 6.8 ms/tick, but
  the freed job time turned into 26 % more search ends (748k vs 592k) and +2.0 ms/tick of Lua update (handling them), so
  server work per tick is the same (49.3 vs 48.9 ms) and the frames got spikier (5.2 % vs 3.7 % > 66 ms).
- Safety of jb8w4_200: 0 asserts, ro mismatches 0, nav leftover errors 0, failed exceptions 0, `par_disabled` 0, 2 tripwire
  parks (handled by parking), 0 script errors; allocator contention 16 %, flush 7.3 ms/tick.
- **Consequence:** with the elastic A* demand, more A* throughput buys more searching, not ticks, on both saves. Threading
  A* (v7 / v8) stays parked; the sensor-scan split (survey above) would face the same "saved time becomes job time" limit
  unless the trim grows with it. The cheap win is the trim value: make 8 the default after a 100-save check (the 100 save
  is at the 20 ticks/s cap, where a larger trim mostly becomes idle time), and maybe try 10-12 on the 200 save. Both need
  the user's OK.

### 100-save check of trim 8: jb8_100 (run 20261118_184605, main 3d27db6, 15 min) [MEASURED] - NOT CLEAN, default on hold
User OK "Yes, check it" (make 8 the default if it holds). Same switches as final_speed_100 except `job_budget_trim_ms=8`.
| 100 save | ticks/s | frames > 66 ms | Lua updates >= 100 ms | frames >= 50 ms | private MB at 5 / 10 / 15 min | errors |
|---|---|---|---|---|---|---|
| Base game | 15.31 | 20.5 % | 217 | | | |
| final_speed_100 (20261118_131447): trim 5 | 19.29 | 1.9 % | 58 | 2,985 | 6832 / 7031 / 7077 | 0 |
| jb8_100 (20261118_184605): trim 8 | 19.37 | 1.5 % | 27 | 927 | 6807 / 6970 / 7082 | **31 script errors / 101 AI CHECKs in the last 1.5 min** |

- Speed held (at the 20 ticks/s cap: server busy 84 %, idle 6.9 ms/tick); search ends 506k vs 524k (-3 %).
- **Not clean:** 101 `CHECK failed` (99 `execution_frame.cpp` "Current run frame is not the frame being unwound", 2
  `execution_unit.cpp`) and 32 tracebacks between 19:00:26 and 19:01:26, after 135 `[find reachable entity type anywhere]
  duplicate "set_think_output" in state ready` from 19:00:02. First culprit chain: build -> ACE collect_building_material ->
  pickup_item_made_of -> pickup_item_type -> find_best_reachable_entity_by_type. The user saw the error dialog. bench.txt
  said "asserts 0" because bench_run counted only "Assertion Failed" (fixed on main b91989f: script_errors / ai_checks).
- **Confound:** the trace fix's grid_trace was active here for the first time ("applied (late)" on main 3d27db6); in
  final_speed_100 and both jb8_200 runs it stood down. Other runs: the duplicate think output also appears with trim 5
  (comb_check_100: 175, cef156_100: 32, no CHECKs) and with trim 8 on the 200 save (6 each, no CHECKs); the base game
  had 2 CHECKs in load_base_200. So trim 8 is a weak suspect, not ruled out. The AI chat investigates; the trim-8 default
  (native/features.ini + tools/bench_run.ps1 defaults) waits for its verdict.
- **Update (2026-11-18, later): trim 8 is the default** (`native/features.ini` + `tools/bench_run.ps1` defaults; user OK
  "make it the default if it holds"). The AI chat found the identical CHECK cascade + crash in run 20261118_074912
  (par7_w4_ab_100: no trim switch, no pcall_reuse, no grid_trace, no aifix; 134 CHECKs), so trim 8 is not required for it.
  Open: a rare AI cascade (2 of 211 runs), cause still unknown.

### Trim 12 on the 200 save: jb12_200 (run 20261118_194137, main 09c5ea0, 15 min) [MEASURED]
| 200 save | ticks/s | frames > 66 ms | Lua updates >= 100 ms | frames >= 50 ms | idle ms/tick | A* ms/tick | search ends | private MB at 15 min | errors |
|---|---|---|---|---|---|---|---|---|---|
| Base game | 12.71 | 16.1 % | 202 | | | | | | |
| final_speed_200: trim 5 | 18.0 | 4.0 % | 185 | 5,757 | 1.5 | 18.7 | 583k | 8,348 | 0 |
| jb8_200: trim 8 | 18.93 | 3.7 % | 120 | 1,622 | 2.2 | 17.4 | 592k | 8,171 | 0 |
| **jb12_200: trim 12** | **19.04** | 3.3 % | 75 | 1,248 | **5.7** | 14.4 | **541k** | 8,020 | 0 asserts, 0 CHECKs, 0 tracebacks |

- **Trim 12 adds nothing over 8** (+0.6 %, noise): the 200 save now idles 5.7 ms per tick (9-25 % per minute), i.e. it is
  at the 20 ticks/s cap apart from spike frames. Beyond 8 the trim only takes time from pathfinding: A* 17.4 -> 14.4
  ms/tick and 8.5 % fewer search ends with the same ticks. **8 stays the default.**
- Consequence for the sensor-scan split (survey above): on both saves the server thread now idles at the cap; the
  remaining gap to 20 ticks/s is spike frames (Lua AI), so extra cores have nothing to buy here. Not built.
- Confound: grid_trace "applied at load" in this run (main 3d27db6+), not in jb8_200 (traces 4.45 -> 4.17 ms/tick).
- The graphics chat compiled on one core at 19:45-19:46 (measure minute 2-3): that minute ran 18.90 ticks/s vs 19.05
  for the rest; no visible effect.

### v7 at 300 / 405 citizens, 4x (2026-11-23) [MEASURED] - v7 does not pay there either
**Why this was run (coordinator's task, plan approved).** The scaling study (`scaling_study.md`) found the job phase
starved at 4x with 405 citizens: 47 % of ticks get < 0.5 ms of jobs, and A* calls per tick fall from 354 (105 citizens)
to 44. The question: does v7 (more A* per millisecond of job phase) pay there?

**Runs.**
- Setup: `bench_run -Playtest`, 4x, 15-min window, on copies of the scaling saves (300 = 1794999000300,
  400 = 1794999000400).
- Exe: all five runs used the **stock exe**, because `-Playtest` without `-SegmentHeap` does not switch it. The pairs
  therefore compare like with like. Players get the segment heap (D5), so the absolute ticks/s here are not the players'
  numbers.
- On = `astar_parallel=2, astar_ro=1, astar_workers=4`.
- Builds: main e7a19ff for par400_off; 86c5a76 for the other three. Between the two, only `native/uihost`,
  `tools/make_release.ps1` and docs changed, so the 400 pair shares one game-side build.
- Smoke run first: par_smoke_200 (20261123_010935, 200 save, 10 min, `astar_ro=2` verify).
  - v7 was ON with 4 workers.
  - Read-only accessors: 2.41 M verified, 0 mismatches. Tile-find port: 0 mismatches.
  - 0 failed batches, 0 asserts.

| run | ticks/s (real speed) | frames > 66 ms | Lua updates >= 100 ms | server busy ms/t | Lua update ms/t | traces ms/t | physics ms/t | jobs ms/t | A* on the server thread ms/t | starved ticks | search ends / tick | private MB at the end |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| Base game | not measured on these copies (user's decision 2026-11-22, `scaling_study.md` 3a). Nearest: 205 citizens, 4x: 12.5 (2.5x), 20.9 % | | | | | | | | | | | |
| par400_off (20261123_012736) | 13.49 (2.70x) | 44.6 % | 475 | 67.2 | 42.2 | 5.78 | 7.34 | 7.13 | 2.70 | 49.3 % | 33.7 | 10,030 |
| par400_on (20261123_020426) | 13.03 (2.61x) | 46.5 % | 606 | 70.4 | 42.9 | 7.21 | 7.55 | 7.85 | 0.66 | 45.8 % | 36.7 | 10,179 |
| par300_off (20261123_022104) | 15.74 (3.15x) | 17.2 % | 208 | 59.9 | 30.3 | 4.38 | 4.61 | 15.02 | 8.38 | 14.5 % | 53.0 | 9,494 |
| par300_on (20261123_023739) | 14.60 (2.92x) | 29.8 % | 353 | 64.3 | 35.3 | 5.19 | 5.02 | 12.66 | 2.72 | 23.6 % | 52.0 | 9,452 |

How the columns were counted:
- Starved ticks = window only (`summary.txt` minus `summary_at_start.txt`).
- Search ends = ClearNodes over all callers, for the whole run (load + settle included).

**Results.**
- **v7 loses on both towns:** -3.4 % ticks/s at 400 and -7.2 % at 300. Slow frames and Lua spikes are up on both.
- **The 300 pair has a confound.** ACE's restock director (`restock_director.lua`: `_are_reachable`, `_is_errand_valid`,
  `consider_errand`, `_rate_item`, plus `terrain.lua` `is_supported`) took 1.05 ms/t in par300_off and 4.81 in
  par300_on, with 10x the calls. At 400 it is 6.2 / 6.5 ms/t in both runs.
  - So ~3.8 ms/t of the 300 pair's +5.0 ms/t Lua update is a restock storm in one run and not in the other: game-state
    variance, not v7.
  - Without it, v7 at 300 is about -1.8 %. Still no gain.
- **Why: the same as on the 100 / 200 saves** (gate 2026-11-18 above).
  - A* on the server thread falls: 2.70 -> 0.66 ms/t at 400, 8.38 -> 2.72 at 300.
  - The freed time does not become ticks. The job phase is deadline-bound and small at 405: 7.1 of 67 ms busy, with
    46-49 % of ticks getting < 0.5 ms. The frame is the Lua update (42 ms/t).
  - At 400 the workers raise search ends +9 % per tick (+5 % per second), and the rest of the frame grows: Lua +0.7,
    traces +1.4, physics +0.2 ms/t.
  - At 300, search ends per second fall 9 %.
  - v7 multiplies only job-phase time, and at 405 there is little of it.
- **The flush (on the server thread)** costs 1.95 ms/t at 400 (23.5 s over the run: parallel 9.0 + serial tails 14.5) and
  3.4 ms/t at 300 (46.3 s: 20.9 + 25.3). The serial tails are larger than the parallel part.
- **Allocator contention:** 18 % / 17 % of locks, only in parallel rounds.
- **RAM:** the same within noise (+150 / -40 MB at the end).
- **Safety: clean.**
  - 0 asserts, 0 AI CHECKs, 0 failed batches, 1 tripwire park per run (handled by parking).
  - The only script errors are two known content errors, both seen before tonight's merges:
    - `swamp_goblins/jobs/spirit_walker/spirit_walker.lua:69` (smoke run);
    - `stonehearth/lib/conversation/conversation_lib.lua:63` "attempt to index local 'animations'", in par400_off, with v7
      off. Earlier in scale_200_4x 20261122_105128 and s4_stepmul300_405_4x 20261122_155139: 3 of 344 run logs.
- **Consequence:** `astar_parallel` stays off. v7 is not a lever at 405 either.

### Design v8 at 405: study proposal (2026-11-23) - NOT BUILT, needs the user's OK
The coordinator's task: if v7 does not pay at 405, write a v8 study proposal and do not build it.

**What would differ from v7.** v8 (design above) lets the workers search during the Lua update, traces and GC. At 405
that is most of the frame (Lua update 42 of 67 ms busy at 400). So v8 is not capped by the starved job phase the way v7
is.

**Ceiling in ticks/s [ESTIMATE].** v8 shrinks only the server thread's job phase.
- At 400: frame 74.1 ms (13.49 t/s).
- Without the A* part (2.7 ms/t): 71.4 ms = 14.0 t/s, **+3.8 %**. This needs the job budget trimmed by as much;
  otherwise the deadline-bound phase refills with other jobs.
- Even with the whole job phase gone (item finders and spatial caches too, which v8 does not cover): 67.0 ms = 14.9 t/s,
  +10 %.

**What eats the ceiling.** The elastic demand, measured on every town so far: more paths back means more AI work in the
Lua update.
- 200 save: +26 % search ends, +2.0 ms/t Lua.
- 400 tonight: +9 % search ends per tick; Lua +0.7, traces +1.4 ms/t.
- v8 searches during the whole frame, so it would return more paths than v7, and draw more of that demand.

**Where v8 could help at 405 instead: path latency, not ticks/s.** With half the ticks starved, searches need many frames
to finish, so hearthlings wait longer for their paths (A* calls per tick 354 -> 44). That is responsiveness in play, and
nothing measures it today.

**Proposed study** (no v8 code: one diagnostic switch, off by default, plus existing switches):
1. **S1 latency probe** (hook diagnostic, ~half a day plus 3 runs, ~55 min).
   - Per A* search: frames and ms from start to solved / exhausted (histogram).
   - Per hearthling: the time from a pathfinder start to `set_current_path`.
   - Runs: 105 / 205 / 405 at 4x.
   - Question answered: are paths at 405 much later than at 105? If they still come back within 1-2 frames, v8 has
     nothing to give.
2. **S2 ceiling run** (existing switch, 1 run, ~17 min): par400 with `job_budget_trim_ms` raised from 8 to 16.
   - Its ticks/s is the most v8 could give at 405, and its search ends / S1 latency show what starving A* further costs.
   - If ticks/s rise less than ~3 %, v8 cannot pay in ticks/s at 405.
3. **S3 O0 census** (diagnostic, as in the step plan above), only if S1 shows long path waits and S2 a ceiling worth
   having. The user decides after S3 whether O2 is built.

**Risk to players:** none (diagnostics, off by default).

**Recommendation:** v8 stays parked for v1.
- It is the largest piece of section 3 and carries the use-after-free risk class.
- Its ticks/s ceiling at 405 is about +4 % before the elastic demand.
- The bigger 405 lever is inside the Lua update: the restock director alone is 6.2-6.5 ms/t at 400, ~15 % of it
  (AI chat's restock items RS1 / RS2, waiting for the user).
- S1 + S2 are cheap if the user wants the path-latency question answered.
