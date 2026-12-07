# Where the AI's server-thread time goes, and exact fixes (2026-11-18)

Branch `ai-perf` (worktree `C:\Dev\StonehearthPerf-ai`). Goal: make Stonehearth's AI cheaper on the server thread
without changing what hearthlings decide or do. No game was run for this document; everything comes from existing runs.

## Data used

- **Native profile** `runs\20261118_032204` (100 save, best configuration: cube fix + destination memo + all fixes,
  `native_prof=3`, 481,655 server-thread samples over 758 s). Named with `tools\native_prof_names.ps1` and, for the Lua
  DLL, `tools\lua_prof_names.ps1 -Map hook\lua51\build\lua-5.1.5.map` (the deployed `x64\lua-5.1.5.dll` is that build,
  SHA256 EE6866DC...).
- **Lua sampler** of the same run (`lua_funcs_all.tsv`, `lua_stacks_all.tsv`, `*_slow.tsv`). It only sees the server's
  "Lua update" phase (171.6 s of 798 s, **21.5 % of the server thread**), and charges the time since the previous sample
  (native calls included) to the Lua line running at the sample. Shares below are converted to % of the server thread
  (wall time, 798 s).
- Decompile (`decompiled_named\`), vanilla + ACE 0.9.6.21b sources (the reference copies equal the dev copy's smods),
  AOC 0.97.1 (`references\aoc.zip`, read only).

Caveat on the native profile: AI code runs inside Coco coroutines with their own C stacks, so inclusive numbers of
the outer loop functions are lower bounds. Inclusive numbers of functions inside the AI (start_thinking and below) are
complete.

## 1. Ranked list

### 1a. Big blocks (native profile, % of server-thread samples)

| block | share | what it is |
|---|---|---|
| A* searches (`AStarPathFinder::Work`) | 27.5 % incl | pathfinding jobs (other chats: MT A*, roadmap 1-3) |
| **Lua VM, all callers** | 26.4 % (leaf in lua dll) | of which **GC ~10 %** (traversetable 5.2, sweeplist 2.7, propagatemark 0.7, udata separation / finalizers 0.8), table lookups 4 %, registry ref ops (`lua_rawgeti`/`rawseti`, luabind handles) 1.9 %, string interning 1.1 %, bytecode interpreter only 2.1 % |
| **Event dispatch** (`EventManager` dispatch lambda `0xFEEBE0`) | 15.2 % incl | every Lua listener call and all work done inside listeners (on_game_loop_once -> start thinking, lease releases, ...) |
| **AI thinking** (`execution_frame_start_thinking_from_stopped 0x10581D0` -> `restart_thinking 0x103A7E0` -> compound actions `0x10B0C30` -> units -> Lua action methods `0x10CB860`) | 14.5 % incl | of which 11.7 % is the Lua action methods themselves (`start_thinking` of every action and what they call: item finders, path finders, destination regions); **framework C++ ~1 % self**, luabind dispatch around it ~2 % |
| - compound-action placeholder replacement (`0x10AB170` -> `_radiant_ai_replace_placeholders 0x10BD290`) | **2.95 % incl** | runs on every compound-action step; luabind object churn + a new CompoundAction wrapper per placeholder -> **fix 2** |
| luabind per-object / per-call machinery (self) | ~4.8 % | new object_rep `0x10DAA70` 1.0, finalizer `0x10D9F00` 1.0 (2.0 incl), `__index` 0.6, class lookups ~0.7, `luabind::object` handles (`0x1E3060`/`0x1E2FC0`: luaL_ref of value + thread) 1.7 |
| ItemFinder / ItemPathFinder / SpatialCacheFiller jobs | 3.1 / 1.9 / ~1.3 % | item searches started by AI thinking |
| idle (Sleep) + idle GC | 7.7 + 4.0 % | not work |

Note: the luabind "overload scoring" functions `0xE61DE0` / `0xE62020` show 3 % inclusive, but almost all of it is the
function they call (`AStarPathFinder::add_destination 0xB39070`, 3.0 %); their own cost is negligible.

### 1b. AI Lua by file (Lua sampler; self time, then depth-4 inclusive)

| Lua | self, % of server thread | incl (4 frames) | notes |
|---|---|---|---|
| `stonehearth/components/pathfinder/ipf_search.lua` (lease listener, line 145-150) | **1.6 %** | 1.4 % in async event dispatch | 73 % of all async event dispatch time; 5.4 % of the time in >= 50 ms stalls -> **fix 1** |
| `stonehearth/services/server/tasks/task_action.lua` (`_start_stop_thinking`) | 1.3 % | **2.5 %** | per start/stop: 3 listen + 3 destroy, 1-2 new closures, `on_game_loop_once`, `__action_can_start_thinking`; also #3 in stalls |
| `stonehearth_ace/monkey_patches/ace_building.lua` + `collect_building_material.lua` + `building.lua` | 1.35 + 0.5 + 0.25 % | 2.2 % | ACE building cost checks; top stall source. **Owned by the building-templates chat**, not done here |
| `stonehearth/components/pathfinder/pathfinder_component.lua` (`set_current_path`) + ACE `ace_follow_path_action.lua` | 0.9 + 0.25 % | 1.0 % | per path step: the whole path converted to a new table of Point3 (`get_path_points`), copied again, `mark_changed` (client path preview) -> O(n^2) per path; next candidate |
| ACE `find_best_reachable_entity_by_type` + `item_finder.lua` + `item_search.lua` | 0.4 + 0.6 + 0.7 % | 1.3 % | item-search creation churn; search key built with `tostring(Point3)` per call |
| ACE `restock_director.lua` | 0.8 % | 0.6 % | AOC already reworks it (V-832 etc.) |
| `radiant/controllers/time_tracker_controller.lua` | 0.8 % | 0.7 % | the timer wheel; already a bucketed design |
| `radiant/modules/events.lua` (`listen`, `listen_once`, `on_game_loop_once`) | 0.7 % | | listener creation; mostly from task_action |
| `ai_service.lua`, `task.lua`, `ai_component.lua`, `task_group_action.lua`, `astar_search.lua`, `find_path_to_entity.lua`, `abort_on_event_triggered.lua` | 0.2-0.4 % each | | |

In the >= 50 ms stalls (35 s sampled): ACE `get_remaining_resource_cost` 2.0 s, **ipf lease listener 1.85 s**,
`_start_stop_thinking` 1.8 s, `find_reachable_entity_type` 0.8 s, `listen` 0.7 s.

## 2. Fixes built (exact, off until tested)

### Fix 1: one shared lease listener for item path searches (`mods\stonehearth_expanded_aifix`, key `ipf_lease_index`)
- **Problem:** every `IpfSearch` (one per (location, filter) item search; hundreds to thousands alive) registers its own listener for
  `stonehearth:lease_released` on `radiant`. Every lease release anywhere calls all of them; each call is a protected
  C++ -> Lua call (lua_cpcall closure + luabind pcall closure + several registry refs) that almost always does nothing.
- **Fix:** one listener; a search is "armed" exactly while stock would hold its listener; while armed, every solution it
  stores is indexed by the entity id. A release calls only the searches indexed under that id, with the stock listener
  body, in start order, each call protected, skipping searches stopped meanwhile (the engine's dispatcher skips
  destroyed listeners the same way). A second start without a stop "leaks" an arming like stock leaks a listener.
- **Why it is exact:** a search without a solution for the released entity could not act in stock either. Solutions are
  only added by the item pathfinder's solved callback (job phase), never inside a lease dispatch; `verify=true` counts
  any exception in game. The only change is the ORDER among the searches called for one release: stock used the
  engine's listener hash order (bucket = global listener counter mod bucket count), which is unspecified and shifts
  whenever any code anywhere creates a listener.
- **Guards:** stands down if AOC is installed (it patches IpfSearch itself) or if `_start_pathfinder` /
  `_stop_pathfinder` / `_on_leased_solution_ready` are not the stock ones (source file + line spans). Switch:
  `mods.stonehearth_expanded_aifix.ipf_lease_index=false`.
- **Offline test** `tools\luarun\tests\ipf_lease_index_test.lua` (runner `tools\luarun\luarun.exe`): stock file with an
  emulation of the engine dispatcher vs the patched file, same random scenario (searches created / stopped / restarted,
  solutions, leases taken / released, callbacks that remove / add other searches mid-dispatch, injected errors,
  add_query failures): **200 seeds x 3,000 steps, 710,457 lease reactions, 0 differences, verify counters 0.**
  Adversarial mode (solutions added synchronously inside a dispatch, which the engine does not do): 8 of 30 seeds
  differ and verify counts 12 "late" cases, so the test and the verify mode do catch a broken assumption.
- **Expected:** ~1.4 % of the server thread on the 100 save, ~5 % of the stall time, less garbage (2 closures + luabind
  refs per listener call) and less memory (one C++ EventListener + handle + closure per search).

### Fix 2: plain-API placeholder replacement (hook, `hook\src\ai_fast.h`, `features.ini ai_rp=1`, verify `ai_rp=2`)
- **Problem:** `_radiant_ai_replace_placeholders` (0x10BD290 -> 0x10BD720) copies a compound-action step's argument
  template and evaluates placeholders (`ai.PREV.item` ...). It wraps every key, value and proxy in `luabind::object`
  (luaL_ref of value and thread, unref), converts the compound action to a shared_ptr and pushes a NEW Lua wrapper of
  it for every placeholder (part of the CompoundAction garbage in the userdata census). 2.5-3 % of the server thread.
- **Fix:** the same Lua-visible operations in the same order with plain stack operations (iteration with `lua_next`,
  `__eval` / `__type` lookups with metamethods, the engine's own pcall wrapper 0x10D6240 for `__eval`, the INVALID
  comparison with `lua_equal`, assignments into a fresh table in the same order so the result's iteration order is
  identical). `__eval` gets the caller's compound-action wrapper instead of a fresh wrapper of the same object; it must
  be the engine's C function (checked per call), which converts it back to the same CompoundAction. Argument 1 must
  carry a metatable seen on an engine-handled call. Any error or anomaly restores the stack and runs the engine
  function from the start, so errors behave as before. Caveat: the placeholders evaluated before the failing one then
  run again, which is visible only for one that is not pure (e.g. `ai.CALL(rng.get_int, ...)` draws again); both
  failure fallbacks were 0 in 2,452,186 calls.
- **Verify mode `ai_rp=2`:** runs both and returns the engine's result; counters `ai_rp_*` in `summary.txt`.
  First check run 20261118_111946 (100 save): 2,452,185 verified, **80 "mismatches"**. Cause: verify evaluates every
  placeholder twice, and some are not pure: `ai.CALL(fn, ...)` calls a Lua function at evaluation time
  (`ai.CALL(rng.get_int, ...)` gives a new random number, `ai.CALL(make_..._predicate / create_..._filter_fn, ...)` a
  new closure), and NaN never equals itself. With `ai_rp=1` each placeholder is evaluated once, in the engine's order.
  Verify now compares guided by the argument template (`vcmp`): keys, iteration order, copied values and copied
  sub-tables must be identical; a position filled by a placeholder may differ only between the two evaluations
  (`ai_rp_impure_placeholder_values`, first 10 logged with path and both values); NaN = NaN (`ai_rp_nan_pairs`); a real
  mismatch is logged with its path and both values. Offline: 0 mismatches with NaN and impure placeholders; planted
  engine bugs (changed copied value, other iteration order) caught 3,005 / 4,289 times.
  **Second check run 20261118_115214 (100 save, 15 min, main 3ef4d13): PASSED** - 2,431,679 verified, **0 mismatches**,
  77 impure placeholder values (all `args.rating_fn`: a new closure per evaluation), 0 NaN pairs, 0 failure
  fallbacks, 0 asserts, no script errors. `ai_rp=1` goes into the combined speed runs.
- **Offline test** `hook\test\ai_rp_test.cpp` (the hook code against a Lua reference of the decompiled engine
  function; random nested templates with placeholders, class tables, logging `__index`, foreign userdata, INVALID
  results, `__eval` errors): **50,000 cases, 0 differences in results, side-effect order and error outcome; verify
  mismatches 0.** A planted bug in the reference gives 634 differences and 654 verify mismatches.
- **Status:** compiles (syntax check); full hook build waits for a free game slot (no builds during other chats' runs).

### Fix 3: one listener per task instead of three per thinking worker (`mods\stonehearth_expanded_aifix`, key `task_listen_index`)
Written from the stock `task_action.lua` / `task.lua` only (no AOC code read for it).
- **Problem:** each worker of a task has its own TaskAction. `_start_stop_thinking` (`task_action.lua:54-122`) creates
  three engine listeners on the task (`started`, `stopped`, `work_availability_changed`) every time that worker starts
  thinking about the task and destroys them every time it stops. Every `work_availability_changed` (a worker takes the
  last unit of work, or gives it back) is then one engine -> Lua protected call per thinking worker. Lua sampler, 100
  save: `_start_stop_thinking` 7.2 s self, `listen` 2.5 s self (mostly from here), `__action_can_start_thinking` 2.0 s
  of 758 s; `_start_stop_thinking` is #3 in the >= 50 ms stalls.
- **Fix:** per task, one engine listener per event while at least one TaskAction is subscribed (destroyed when the last
  one leaves), and a Lua list of the subscribed TaskActions. The stock function is copied verbatim except the three
  `radiant.events.listen` lines, which subscribe to the list; the handles answer `:destroy()` like engine listeners, so
  the stock stop branch and `TaskAction:destroy()` are untouched. A dispatch behaves like the engine's: the list as it
  is at dispatch, handles destroyed meanwhile skipped, each call protected (errors reported), `UNLISTEN` honoured, the
  same handler (`self._start_stop_thinking` at subscribe time) with the event's arguments.
- **Why it is exact:** a handler reads only the task (state, workers, running actions, work left) and its own action,
  and can only stop its own action thinking, so the handlers for one event cannot affect each other. The only change is
  the order among the TaskActions called for one event (subscription order instead of the engine's listener-hash order,
  which is unspecified and shifts whenever any code creates a listener), the same class of change as Fix 1. All three
  events stay subscribed exactly while stock would hold the listeners (nothing is assumed unused).
- **Guards:** stands down if AOC is installed or if `_start_stop_thinking` (54-122) / `destroy` (213-244) are not the
  stock ones. Switch: opt-in since 2026-11-20, `mods.stonehearth_expanded_aifix.task_listen_index=true` (it was on by default
  until then).
- **In-game check, tlioff_100 (runs\20261120_035203, fix off) vs valid3_100 (runs\20261120_033531, fix on), same
  build, 100 save, 1x, 15 min:**

  | | on (valid3) | off (tlioff) |
  |---|---|---|
  | t/s | 19.42 | 19.47 |
  | Lua update | 10.09 ms | 10.08 ms |
  | frame | 43.1 ms | 42.2 ms |
  | server GC | 149 x 42.9 ms | 178 x 41.1 ms |
  | memory 5 / 10 / 15 min | 6,691 / 6,892 / 6,945 MB | 6,700 / 6,903 / 6,996 MB |

  - With the fix on, the run counted 1,000,000 subscriptions in 15 min (~56 per tick).
  - Everything is within run-to-run spread: the end-of-run live Lua heap swings by 110-145 MB in either direction
    between run pairs (here 1,042 on / 932 off; jobdiag 1,050 v1 / 905 v2).
  - It is exact, but it has no measurable gain, so it is opt-in now (it has already cost one bug: the log format error
    at 100k subscriptions).
  - The place it could still pay is the 4x / 200 save (3,000,000 subscriptions in rs4x3b's 40 min, ~20x the rate per
    real second). Only a 4x on/off pair there would justify switching it back on.
- **Offline test** `tools\luarun\tests\task_listen_index_test.lua`: the real stock `task_action.lua` + `task.lua` with an
  engine emulation (listeners by global id in hash order, snapshot, skip destroyed, protected calls, async queue,
  game loop), 12 workers, random tasks / think starts and stops / starts / runs / stops / destroys / worker removal /
  think callbacks / injected errors. **300 seeds x 3,000 ops: every action's own call sequence, flags, every task's
  state and the errors identical after every op; 1,591 think stops caused by task events; engine listeners on tasks
  25,431 -> 10,101.** Mutation `alive` (call destroyed handles) fails 26 of 30 seeds; mutation `reverse` (dispatch in
  reverse order) passes, i.e. the order among workers does not matter.
- **Expected:** roughly 0.5-1 % of the server thread on the 100 save (the `listen` / `destroy` churn and the per-worker
  engine calls on `work_availability_changed`); unconfirmed until the combined run.
- **2026-11-19 re-check: v1 made Lua garbage, v2 (handle reuse) removes it.** The update-phase sampler, per tick, on the
  100 save at 1x (15 min runs). Before Fix 3 (2026-11-18: par7pace, pace, cef156, comb_check), stock
  `_start_stop_thinking` 0.47-0.57 ms plus `listen` 0.15-0.18 ms (part of it other listeners), about 0.7 ms. With
  Fix 3 v1 (jb8, astar_diag, pathprobe, night_final, dayfinal, jobdiag), the fix's functions 1.00-1.09 ms
  (`subscribe` the largest, 0.46 ms in jobdiag_100) plus `listen` 0.07-0.08 ms, about 1.1 ms. Over the same time
  the total Lua per tick fell (13 -> 10 ms, other fixes). The sampler is biased (see the job-phase note below), so
  this is a pointer, not a measurement. The offline cause it pointed to: v1 made each subscription a new 7-field
  table, about 1.2 KB of Lua garbage per think stop + start (stock's listeners are native objects). When a task's
  last thinking worker stopped, v1 also dropped the task's record and rebuilt it (3 lists, 3 closures) at the next
  start, about 4.3 KB per cycle. Every byte becomes incremental-GC work.
  - **v2 (2026-11-19, same exactness):**
    - A handle is a 4-slot array `{ obj, fn, list, slot }` with `destroy` from a metatable.
    - `destroy` sets its slot to `false` at once (dispatch skips it, compaction removes it and renumbers the slots)
      and puts the handle in a pool of up to 1,024 for the next subscribe.
    - A handle's only holder is its TaskAction field, which stock always clears right after `destroy()`
      (`task_action.lua:109-120`, `230-243`; no other base game or ACE code touches these fields). So a reused
      handle cannot be destroyed by a stale holder. A handle removed by `UNLISTEN` is not pooled; our handler never
      returns it.
    - When the last subscriber leaves, only the three engine listeners are destroyed. The record stays, holds no
      reference to the task (`TASKS` is weak-keyed), and re-listens with the same closures.
  - **Offline bench** (`tools\luarun\tests\task_listen_index_bench.lua`: real stock `task_action.lua` / `task.lua`,
    emulated engine listeners, Lua garbage with the GC stopped), per stop + start cycle:

    | case | v1 | v2 |
    |---|---|---|
    | 50 workers thinking on the task (interpreted DLL) | 1,240 B, 1.9 us | 88 B (stock's own think-progress closure), 1.6 us |
    | the task's only thinking worker (interpreted DLL) | 4,288 B, 4.8 us | 1,504 B, 3.4 us (the same as stock's emulation: three engine listens are needed there) |
    | 50 workers (JIT DLL) | 720 B | 49 B |

  - **Equivalence test** `task_listen_index_test.lua`: 300 seeds x 3,000 ops, identical to stock on both DLLs.
    Mutation `alive` (a destroyed handle stays in its slot) fails; `nopool` (never reuse) and `reverse` pass.
  - The log now shows a count line at 100,000 subscriptions and every 1,000,000:
    `task_listen_index: N subscriptions, M handles made (X % reused), D dispatches, C calls`. From it, N over the
    run's ticks gives the real think-cycle rate, which the sampler cannot give.
- **Job-phase sampler note (jobdiag_100, run 20261119_232649).** The hook's sampler fires on Lua's count hook every
  1,000 VM instructions. It records a sample only when 0.25 ms have passed since the last one, and charges the sample
  with all the time since then, native C++ work included. A Lua-bound job shows samples of about 252 us
  (SpatialCacheFiller with the ACE restock predicate). The A* callbacks show 355-385 us on almost every line, so
  after the 0.25 ms mark it takes about 120 us more to reach the next 1,000 Lua instructions: those windows are
  mostly native work. Pure Lua does 1,000 instructions in about 5-10 us (measured in jobdiag2_100, below; the
  earlier estimate here was 10-20 us).
  - So in job-phase pcalls a line's total names the Lua that runs right after native work, not where the time goes.
  - In the stop cascade (native frame `stop_thinking` -> Lua `TaskAction:stop_thinking` -> native ...), the only
    Lua between the C++ frame calls is task_action's few lines and the fix's three destroys. These collect the native
    frame time (aifix `destroy` :482 1.7 s, `_start_stop_thinking` :527 0.8 s, `compact` :430 0.7 s in 15 min).
  - `get_previous_compound_action` (ai_service.lua:439-455) is the same case after native `start_thinking`.
  - The callback total (astar_search.lua:102, 576 us per call) is pcall-boundary time, so it too includes the
    native AI work done inside the callbacks.
- **jobdiag2_100 (run 20261120_023641; `job_lua_diag=2`, a sample at every 1,000 Lua instructions inside job-phase
  pcalls; with Fix 3 v2; 19.48 t/s).** Samples now count instructions, so the time per sample shows how much native
  work sits between them:

  | job | samples | us per 1,000 instructions | reading |
  |---|---|---|---|
  | ItemFilterFinder | 2,005 | 3.5 | pure Lua |
  | SpatialCacheFiller | 365,077 | 4.7 | pure Lua (filter calls) |
  | ItemFinder | 245,549 | 26.5 | ~18 % Lua |
  | A* callbacks | 222,956 | 182 | ~3 % Lua |

  - The A* callbacks take 3.58 ms/tick (680 us per solved callback, about 2,000 Lua instructions each; ~12,300 Lua
    instructions per tick). The Lua bytecode in them is 0.06-0.12 ms/tick, plus at most 0.03 in the unsampled tails.
    The range comes from the calibration: 4.7 us per 1,000 (the whole SpatialCacheFiller job) or ~10 us (MT A* chat:
    pure-Lua rows inside the callbacks, e.g. desires_tracker get_needed_material_count 9.8 us, ACE get_quality 13.9).
    The MT chat names the native work called from that Lua: new path searches started from the callbacks (create /
    add_destination / start, ~105-123 us per sample), the engine AI framework (set_think_output, execution frames,
    compound actions), entity queries and luabind. native_prof=4 (native stacks only inside job-phase Lua callbacks)
    names the engine AI-framework functions; see below.
  - **Correction (nprof4_100, MT A* chat):** "~97 % native" was wrong. Instruction counts miss the costly
    instructions: table creation, C API calls, incremental GC steps, allocation. The leaf modules inside the
    callbacks are:
    - engine 49 %;
    - Lua DLL 32 %;
    - our hook 11 %: hook+47830 6.7 % is `hk_cube_round` (cube_round_fix's SSE4.1 rounding, called by the region point
      iterator on every step), and hook+36A60 2.8 % is `lslab::alloc`, the Lua slab allocator;
    - ntdll 6 %.

    So the Lua runtime (VM + C API + GC + slab allocation) is ~35 % of the callback time, and native engine-side code
    (with the rounding) ~56 %. The bytecode figures below count instructions only, and undercount the Lua side the same
    way.
  - By area (charged time includes the native work before each sample):

    | area | share of instructions | charged ms/tick | Lua bytecode ms/tick (x 4.7 us; double it at ~10 us) |
    |---|---|---|---|
    | aifix (task_listen_index, ipf) | 18.8 % | 0.313 | 0.011 |
    | actions (stock + ACE) | ~20 % | ~0.5 | ~0.01 |
    | pathfinder plumbing | 10.9 % | 0.295 | 0.006 |
    | radiant helpers | 9.9 % | 0.275 | 0.006 |
    | leases | 5.7 % | 0.125 | 0.003 |
    | ai_service :439-449 | 3.2 % | 0.114 | 0.002 |
    | task_action / task.lua | 2.2 % | 0.059 | 0.001 |
    | all A* callback Lua | 100 % | 2.234 sampled | 0.058 |

  - **Answer to the jobdiag_100 question (revised with the correction above):**
    - The aifix rows' bytecode is ~0.01 ms/tick, so no cut to those instructions in `destroy` /
      `_start_stop_thinking` / `compact` pays.
    - What the Lua side costs beyond instructions is mostly allocation and GC, and v2 already removed aifix's
      garbage (tlioff vs valid3: no measurable difference).
    - The rest is the number of native calls per AI step (frame start/stop, engine listeners, path and lease calls).
      Fewer of those is not exact by construction (it moves when think results arrive).
  - **v1 vs v2 in game (jobdiag_100 vs jobdiag2_100, same save, different runs):**
    - The update-phase sampler (same mode in both) charges aifix 1.049 -> 1.262 ms/tick. But it names the Lua after
      native work, as above.
    - The totals point the other way:
      - Lua update 10.37 -> 10.23 ms;
      - frame 43.0 -> 42.0 ms (mostly the job phase, which depends on the A* workload);
      - live Lua heap at the end 1,050 -> 905 MB;
      - server GC 159 cycles x 43.0 ms -> 185 x 39.5 ms.
    - All of this is within run-to-run spread. tlioff_100 (Fix 3 off) against valid3_100 (same build) is the clean
      test.
  - **GC atomic() column 0, confirmed real (MT A* chat):** the split worked, and no atomic() step ran inside job-phase
    Lua. So the 15-24 ms windows and the 48 ms callback maximum here, like restock_director:1146's 62 ms in
    jobdiag_100, are not atomic pauses. That corrects the "17 ms maxima are GC" reading of jobdiag_100. The cause is
    open; the MT chat names its own diagnostic's lock as one candidate.
- **nprof4_100 (run 20261120_050004; native sampler only inside job-phase Lua callbacks, 65,009 samples, 19.50 t/s):
  the AI-framework side.** The names come from strings near each function, so single names are rough (one is
  "ai_assert_check_failed" at 52 % inclusive). The shape of the chain is clear:

  | inclusive | function (name as mapped) |
  |---|---|
  | 56.5 % | `compound_action_all_frames_ready_setting_think_output` 0x10B0C30 |
  | 53-55 % | execution frame: think progress callback 0x10932B0, `ExecutionFrame::start_thinking` 0x1054EB0, start thinking from stopped 0x10581D0, restart thinking 0x103A7E0 |
  | 50.7 % | `radiant::lua::ai::LuaAction` shared helper 0x10CB860 (self 7.6 %): the engine calling a Lua action method; <- `LuaAction::vfunc_19` 0x10CD8C0 4.3 %, vfunc_20 2.0 %, 21-23 |
  | 42.5-42.8 % | `radiant::lua::ai::ExecutionUnit::vfunc_6` 0xF6E540 -> set think output (0xF6FC70) -> unit ready from thinking 0x1077D80 |

  Names from naming pass 3 (docs\re_symbols.tsv, main a3c45a2). The `ai` object of a Lua action is the engine's
  `radiant::lua::ai::ExecutionUnit`, so the class that think_output_probe looks for in `_radiant.ai` is most likely
  registered under that name.

  - **Reading:**
    - Over half of the native time under the job-phase callbacks is one cascade: a Lua action's
      `ai:set_think_output` -> the unit is ready -> the compound action composes its steps' outputs (replacing the
      `ai.BACK(n)` placeholders: `str_replace_placeholders` 1.3 % self) -> the parent frame's think output -> the
      next steps start or restart thinking (which starts new searches) -> and on up.
    - That is ~1.9 ms/tick of the 3.5 ms/tick at 1x on the 100 save. It includes the next steps' own Lua: 0x10CB860
      is the engine calling Lua action methods, such as their `start_thinking`. So a repeated think output costs the
      framework C++ plus every later step's Lua start_thinking and the searches that starts.
    - Smaller AI-framework items: `execution_frame_making_protected_call` 0.5 % self, `compound_action_compose_utility`
      0.4 %, C++ exceptions thrown and caught (`__CxxCallCatchBlock` 0.6 % self, `CatchIt`), malloc / free 3.4 %.
    - Not mine (MT A* chat):
      - the destination region rebuild for new searches, ~17-18 % of callback samples: the point iterator 0x36C420
        under the nav filter 0x65DAF0 <- BA67A0, 8.3 % self + 2.7 % children, plus 6.7 % `hk_cube_round` called on
        every step. An exact fix, `region_iter_fix`, is queued (nprof4_rif_100 and a 4x run against rs4xc).
        - It stacks with the think-output lever: the rebuild runs inside the searches that the cascade starts. Fewer
          repeated think outputs means fewer rebuilds, and each rebuild gets cheaper.
      - ClearNodes after solves, ~5 %, with no exact cut;
      - the "luabind::error::ctor_or_dtor" rows, which are generic names. One of them, B86AB0 <- B87600 at 2.85 %, is
        the FilterResultCache -> Lua filter path.
  - **Lever:** the cascade is native, so the only Lua-side lever is fewer `set_think_output` calls. The open question is
    how many repeat the unit's previous output (the same path or destination solved again): each one re-runs the
    cascade and restarts the later steps' thinking.
    - Skipping repeats would change when those steps think, so it is a timing change: opt-in at best.
    - First measure it with a logging-only count per action of calls with an identical output.
  - **Built: aifix `think_output_probe`** (diagnostic, logging only; `mods.stonehearth_expanded_aifix.think_output_probe = true`;
    a report every 5 min).
    - The calling actions (494 calls in stock and ACE) hand `ai` on to service functions that may pass it to native
      code, so a Lua proxy for `ai` is not safe.
    - The probe patches the native class instead. It finds the luabind class in `_radiant.ai` that owns
      `set_think_output`; the engine DLL has the `__luabind_classrep` / `__luabind_class_map` machinery and both
      method names. It puts pass-through functions in front of `set_think_output` / `clear_think_output`: same
      arguments, same results, errors not caught. It checks that the class answers with them, and undoes both
      otherwise.
    - Per calling Lua function (file:line) it counts:
      - sets;
      - same output as the unit's previous set (one level into tables), and of those the same game tick;
      - sets after a Lua clear, and of those the same output;
      - clears;
      - the real time inside the native calls (= the cascade).
    - The native code already logs true duplicates (a set while ready: `duplicate "set_think_output" in state ready`),
      and there are few: 76 in valid3_100, 61 in rs4x3b, 83 in nprof4. So repeats, if they matter, are clear-and-set
      cycles or re-sets after a restart, which this counts.
    - **Not testable offline against luabind.** The offline test (`think_output_probe_test.lua`) uses a luabind-like
      class: pass-through, error pass-through, exact counts, and refuse / ignore / not found -> nothing changed. In
      game, the first run says which happened:
      - `think_output_probe: applied` plus `patched code is running`: it counts;
      - `applied` but no running line: the class took the function but instances don't use it, so it counts nothing
        and changes nothing;
      - `NOT applied (...)`: the namespace listing or the refusal, for a next attempt.
    - **v1 result (tocheck_200, runs\20261120_085042):** `NOT applied (no class with set_think_output in _radiant.ai
      (AIContext ActionIndex ChildUtilityAccessor CompoundAction EntityState EntityStateStorage ExecutionFrame
      ExecutionFrameStack LuaAIContext LuaThread ...))`. Naming pass 3 shows both `AIContext::set_think_output` and
      `LuaAIContext::set_think_output` (with `clear_think_output`) registered, so the class objects simply do not
      answer member lookups.
    - **v2 (patches a live `ai` object's metatable):**
      - A one-shot hook on stock `TaskAction:start_thinking` (168-177) sees the first `ai` objects.
      - For each new metatable, its `__index` (function or table) answers `set_think_output` / `clear_think_output`
        with the counting wrappers and passes every other key to the original.
      - It refuses a protected metatable, one shared with the entity (every luabind object would then pay a Lua
        lookup), or one without the methods, and undoes it if the object does not then answer with the wrappers.
      - The hook removes itself after 2 patched types or 2,000 calls.
      - Lines to look for: `think_output_probe: patched an ai object of type <type> (__index <function|table>)`, then
        `patched code is running`; or `an ai object was not patched: <why>`.
      - Offline test v2 (`think_output_probe_test.lua`): off / not stock / the three refusals / applied with a function
        `__index` (pass-through, errors, exact counts) / a second type with a table `__index` / the hook removing
        itself, on both DLLs.
    - **v2 result (tocheck2_200, runs\20261120_123319; 1x, 2 min, 0 script errors):** `on`, `applied`, then `an ai object
      was not patched: it shares its metatable with entities; nothing changed for it`. No `patched code is running`
      line.
      - luabind gives the `ai` context the same instance metatable as entity userdata, and `__index` dispatches by
        class internally. So a Lua-side hook on `set_think_output` would run a Lua function on every member lookup of
        every luabind object: entities, components, points. That would slow the game and distort the probe's own
        timings.
      - **Parked; no v3 in Lua.** The question only matters for a v2 optimisation. The cheap way to answer it is a
        counter in the native hook at `LuaAIContext::set_think_output` / `clear_think_output`: the caller via
        `lua_getstack(L, 1)`, the repeat check on the output table. That belongs to the hook owner, after v1.

## 3. Next candidates (not built)

| candidate | size | exact? | note |
|---|---|---|---|
| **BUILT 2026-11-21 as aifix `path_tostring_cut` (on by default, below, for `find_path_to_reachable_entity` only).** `Path::__tostring` 0xEBC970, 1.24 % incl inside job-phase callbacks. Two stock solved callbacks stringify the path whatever the log level: `find_path_to_reachable_entity.lua:64-66` and `find_path_to_entity.lua:67-72` (the same text built into `msg`, then `self._log:spam(msg)` and `ai:set_debug_progress(msg)`) | ~1 % of callback time | `find_path_to_reachable_entity`: yes, built. `find_path_to_entity`: not built. `AIContext::set_debug_progress` (0xF0FA58) is a 6-byte jump to the ExecutionUnit implementation, which appears to log the text (at DEBUG level, or for the AI debugger's entity), so ignoring the text could not be shown | Stock files. `follow_path` already passes `path` raw. |
| TaskAction think churn: the listener part is now **Fix 3 `task_listen_index`** (below). Left: 1-2 closures per think start, `on_game_loop_once` per `start_thinking` | rest < 0.5 % | `on_game_loop_once`: no (moving the delayed starts changes their interleaving with other game-loop callbacks inside one loop) | AOC V-160 / V-172 cover this area for AOC users. The ai-perf chat saw the first 60 lines of AOC's `v160_wins.lua` on 2026-11-18, before the no-AOC-code rule; the user then OK'd building it here without AOC code (2026-11-18), and Fix 3 deliberately takes another route (no closure caching; all three listeners kept) |
| **ALREADY BUILT (server-phases chat, 2026-11-18): `pcall_reuse=1`, default on** (`hook\src\lua_cb_core.h`, docs\server_phases.md; call counts in hook.log `pcall_reuse (server thread): N calls (per tick), reused, closures created ...`). luabind pcall wrapper `0x10D6240`: new error-handler C closure per call. Not built: the event dispatcher's `lua_cpcall` closure per listener | garbage per call | yes (closure identity is not observable; the handler 0xC6A8E0 uses no upvalues / env) | generic, all C++ -> Lua calls |
| **BUILT 2026-11-21 as hook `lb_fin_skip` (off until measured; `hook\src\lb_finalize.h`).** luabind finalizer `0x10D9F00` (luabind's `destroy_instance`): looks up `__finalize` through `__index` for every collected object | ~1 % | yes. The proof: the engine's other two uses of the string are luabind's Lua-class machinery, and no C++ registration names it. No Lua / JS / JSON file of the dev copy's mods or any Workshop item mentions it (67 archives, 35,382 files, 69 loose scripts; control `__init`: 347). A C++ class whose own `__index` answers any key is the one case a static check misses; `lb_fin_skip=2` counts it in game | generic (server and client) |
| **BUILT 2026-11-21 as stonehearth_expanded_ace PATCH 53 `path_points_reuse` (on by default, below; ACE's run only).** `set_current_path` / `get_path_points` per path step | ~1 % | yes: the per-mover point table is reused. `FollowPath::get_path_points` (0xE9D750) converts the member at +0xF8, whose only writer in the FollowPath code is the constructor; the Lua version sets `_points` only in `__init`. Verify mode compares every step | The client path preview reads `set_current_path`'s copy, unchanged. Stock's run (no ACE) and `chase_entity` (:376) are not covered |
| `find_reachable_entity_type` key `tostring(Point3)` | ~0.15 % | needs the exact Point3 format | small |
| GC (~10 %) | | | every removed allocation above helps; top garbage: weak_ptr<Entity> wrappers, Point3, CompoundAction, AIContext |

Gameplay behaviour work (roadmap section 10: builders waiting for another worker's block, ladders removed while still
needed) is not part of this list; it changes behaviour and needs play tests.

## 4. Switches

| fix | on | off (default) | verify |
|---|---|---|---|
| ipf_lease_index | folder `C:\Dev\Stonehearth\mods\stonehearth_expanded_aifix` present (copy of the repo's `mods\stonehearth_expanded_aifix`) | folder absent; `bench_run.ps1 -NoAiFix` or `-Vanilla` parks it for a run; or `"mods.stonehearth_expanded_aifix.ipf_lease_index": false` in user_settings.json | `"mods.stonehearth_expanded_aifix.verify": true` (log lines `ipf_lease_index VERIFY: ...` every 20k events) |
| task_listen_index | opt-in since 2026-11-20: `"mods.stonehearth_expanded_aifix.task_listen_index": true` | default, or mod absent | offline test only; count line at 100k / every 1M subscriptions |
| ai_rp | `features.ini ai_rp=1` (bench_run `-Set "ai_rp=1"`) | `ai_rp=0` | `ai_rp=2` (summary.txt `ai_rp_mismatches`) |
| ai_position_check (opt-in; Lua GC timing only, allowed by the user 2026-11-18) | `"mods.stonehearth_expanded_aifix.ai_position_check": true` (mod deployed) | default | offline test only |
| path_tostring_cut (exact) | `"mods.stonehearth_expanded_aifix.path_tostring_cut": true` (bench_run `-AiFixMods "path_tostring_cut=true"`; baked copy only; the dev mod copy stands down, its logger category differs) | default | offline test `tools\luarun\tests\path_tostring_cut_test.lua` (8 scenarios x log levels 0 / INFO / SPAM, same calls and log lines as stock; 3 mutations fail it) |
| lb_fin_skip (exact; hook) | `features.ini lb_fin_skip=1` (bench_run `-Set "lb_fin_skip=1"`): a 2-byte jump at 0x10D9F29 over the lookup, after byte checks of the whole block | `lb_fin_skip=0` | `lb_fin_skip=2`: the lookup is kept; an entry hook counts instances that answer `__finalize` (hook.log `lb_fin_skip VERIFY: ...`, a count line every 2^20 finalizations); offline test `hook\test\lb_fin_test.cpp` (real stonehearthd.dll image + real Lua DLLs; 2 mutations fail it) |
| path_points_reuse (exact; stonehearth_expanded_ace PATCH 53) | `"mods.stonehearth.stonehearth_expanded_path_points_reuse": 1` (bench_run `-StonehearthMods "stonehearth_expanded_path_points_reuse=1"`) | default (0) | `2` = verify: also reads the points every step and logs `path_points_reuse VERIFY: ...` if they ever differ (count line every 100k steps); offline test `tools\luarun\tests\path_points_reuse_test.lua` (8 scenarios x modes 1 / 2 x log levels 0 / SPAM, same calls, current-path copies and log lines as ACE; 3 mutations fail it) |
| pet_friend_scan (exact; on by default) | default | `"mods.stonehearth_expanded_aifix.pet_friend_scan": false` (bench_run `-AiFixMods "pet_friend_scan=false"`) | `"mods.stonehearth_expanded_aifix.verify": true`: every remembered suspended answer is asked again (log `pet_friend_scan: VERIFY mismatch ...`, the count in the line every 5,000 calls; 20,000 before 2026-12-04); offline test `tools\luarun\tests\pet_friend_scan_test.lua` (section below) |
| pet_dist_sq (exact; inside pet_friend_scan; OFF until its in-game verify run) | `"mods.stonehearth_expanded_aifix.pet_dist_sq": true` (bench_run `-AiFixMods "pet_dist_sq=true"`) | default | `verify = true`: stock's `(a - b):length_squared()` computed too and compared (log `pet_friend_scan: VERIFY distance mismatch`, the count in the pet line); offline test `pet_friend_scan_test.lua` section I; docs\lua_update_item26_round2.md |
| mob_reuse (exact; OFF until its in-game verify run) | `"mods.stonehearth_expanded_aifix.mob_reuse": true` (bench_run `-AiFixMods "mob_reuse=true"`) | default | `verify = true`: every reused answer also computed by the stock function (log `mob_reuse: VERIFY mismatch`, counts in the line every 1,000,000 calls); offline tests `mob_reuse_test.lua`, `pet_friend_scan_test.lua` section I; docs\lua_update_item26_round2.md |
| builder probe (diagnostic) | folder `mods\stonehearth_expanded_buildprobe` present | absent | - |

### Section-3 switches in game (2026-11-22, 200 save, 1x, main a245eb9 / 8f054a7)

The dev copy's smods, hook and ACE fix file were the same in all three runs (rebaked only at 01:55, after the last).

**Verify pass `aiverify_200`** (runs\20261122_011019, 600 s, not MEASURING):
- `lb_fin_skip=2`: 96,468,992 luabind instances finalized, **0 answered `__finalize`** (hook.log count lines; no
  "answered" line).
- `path_tostring_cut`: applied, `patched code is running`, 0 script errors in the game log.
- `path_points_reuse=2`: **did not run.** The log says `NOT applied (could not make ACE's follow_path logger (category
  c.follow_path))`.
  - Cause: the game's `loadstring` is stonehearthd 0xC68890, a C function that refuses bytecode and calls
    `luaL_loadstring`. It drops the chunk name, so the chunk named after ACE's file had no `@` source, and
    `create_logger` (radiant/lib/env.lua `__get_current_module_name`) fell back to `c`. The offline test had used the
    standard `loadstring`, which keeps the name.
  - Fixed in e629678: the logger is a plain table, so the patch makes one and gives it ACE's category, a clear prefix /
    entity and that category's level.
  - The test now models the game's `loadstring` and gives every other category the other log level. The old code
    fails it with the game's own message, and 3 mutations fail on the log lines.
  - Not run in game since the fix.

**Timing: `aicut_on_200` (runs\20261122_012150) vs `aicut_off_200` (runs\20261122_013826)**, 900 s each, MEASURING,
`native_prof=2` in both. The "on" run had `lb_fin_skip=1` + `path_tostring_cut`; `path_points_reuse` did not apply
(above).

| row (ms/tick) | on | off |
|---|---|---|
| ticks/s | 19.09 | 19.14 |
| server busy | 47.57 | 47.75 |
| tick | 18.10 | 17.48 |
| lua_update | 15.24 | 14.60 |
| jobs (deadline-bound) | 22.96 | 23.70 |
| lua_traces | 3.75 | 3.78 |
| gc_idle | 1.44 | 1.38 |
| Lua updates >= 100 ms (count) | 131 | 113 |

- The plain rows are inside the spread of the 1x 200-save runs: lua_update was 14.37-15.22 in segval / ffw /
  survey_prof / churn / churn_slow. At 1x the job phase fills the time up to its deadline, so busy and jobs move
  together.
- **lb_fin_skip, native profile**: luabind `destroy_instance` 0x10D9F00 drops in share of all server-thread samples.

  | 0x10D9F00 | on | off | survey_prof_200 (off, 2026-11-21) |
  |---|---|---|---|
  | self | 1.04 % | 1.21 % | 1.27 % |
  | incl | 2.18 % | 2.46 % | 2.56 % |

  The inclusive drop of 0.28-0.38 points is **about 0.13-0.18 ms/tick** at ~47.6 ms/tick busy. It is exact: 0 of
  96.5 M in game, and the static check above.
- **path_tostring_cut**: not measurable here.
  - `Path::__tostring` 0xEBC970 is below native_prof.tsv's listed rows in both runs (incl < 0.65 %).
  - The Lua sampler covers the update phase only, not the job-phase solved callback.
  - From the job-phase profile (1.24 % of ~3.5 ms/tick of callbacks) it is **about 0.04 ms/tick**: under the
    0.1 ms/tick bar, so it stays opt-in.
- **path_points_reuse, size of what it could save**: ACE's `get_path_points` line (ace_follow_path_action.lua:90)
  costs 265-371 ms over ~17,200 ticks, about **0.02 ms/tick** in both runs (Lua sampler, native call included). With
  the points tables' garbage it is still well under 0.1 ms/tick, so it stays opt-in. A timing re-run would not show
  it; only an in-game verify of the fixed patch is left, if it is ever wanted.

### ai_position_check (added after the server-phases chat's finding)
`ai_component.lua:516` traces every AI entity's location; on every movement step `_on_position_changed` (703-715) looks
up the mob component (new wrapper), reads the location (new Point3) and measures the distance to where the AI loop
started (stale after 64 blocks). Position callbacks are ~80 % of trace firing (4.4 % of the server thread on the 100
save, docs\server_phases.md on branch server-phases). Fix: return at once when the state is already stale (exact: the
step could only set it again) and reuse the mob wrapper (same component; garbage only). Offline test
`tools\luarun\tests\ai_position_check_test.lua`: 600,000 random steps / teleports / loop starts, stale flag and captured
location identical after every call; mob lookups 535,948 -> 30,506. The trace firing itself (C++ -> Lua call per step)
stays.
The other finding, AI threads waking from `sleep_realtime(0)` (`ai_component.lua:563-606`, timers_real 1.4 ms/tick):
that loop is the "thought or aborted without yielding" back-off (status "confused"), i.e. game behaviour; the probe now
counts these back-offs by abort reason so the actions that start and abort at once can be found (e.g. a builder whose
chunk permit was taken between thinking and starting).

### pet_friend_scan (scaling study finding, 2026-11-22)
**Finding** (docs\scaling_study.md on branch scaling-study; runs 20261122_092839 .. 112435, every fix on):
- Stock `pet_lib.get_friends_nearby` (`pet_lib.lua:4-54`) walks every citizen of every friendly player on each think.
  Its only caller is the pets' idle "check out random friend" (`check_out_random_friend_action.lua:17`).
- Window ms per tick, 105 / 205 / 305 / 405 citizens: 4x 0.27 / 0.69 / 1.29 / 2.50 (k 1.6), 1x 0.07 / 0.18 / 0.38 / 0.74.
  The copies added no pets, so this is pets x citizens, with more re-thinks in a busier town.
- Where its time goes (lua_stacks_all.tsv, 101820 / 112435): the per-citizen `is_entity_suspended` chain 50 / 52 %,
  location + distance 15 / 16 %, `is_valid` 8 %, iteration + insert 12 / 9 %.
- The chain: `entities.lua:93-95` -> `has_buff 824-831` -> `get_component('stonehearth:buffs')` ->
  `BuffsComponent:has_buff 78-81` -> `_sv.ref_counts[...]`.

**What the caller relies on:**
- Friends in stock's order: they go into a WeightedSet keyed by entity, whose hash layout (so `pairs` order, so the
  random pick for the same roll) depends on insertion order.
- The count (it weighs the owner); nothing else.
- So a spatial query or a per-tick cache of positions would not be exact: positions change inside a tick (movers,
  `move_to`, carrying), and a different order changes the pick.

**The fix (aifix `pet_friend_scan`, exact, on by default):** stock's function with one change. A valid citizen's
suspended answer comes from a memory: id -> the citizen object (weak) and stock's own answer for it.
- The memory is dropped by a generation counter that wrapped buffs-class functions advance:
  - `add_buff` / `remove_buff` with the suspended buff's uri, before and after the call (only these two write
    `ref_counts[uri]` for that uri);
  - `destroy` (`__user_destroy` with ACE's class library) and `restore` (the component removed, or loaded).
- Inside a wrapped writer nothing is remembered or used, and a writer that raises leaves that state on (stock answers
  from then on).
- An invalid citizen still gets stock's `is_entity_suspended` call, so its answer or error is unchanged.
- The class is wrapped at the first call, after ACE's mixin. Every call checks the wrappers, `has_buff` and
  radiant.entities' two functions, and the fix stands down for the session if any changed.
- Only stock's or ACE 0.9.6.21b's writer spans are accepted.

**Why it is exact:**
- `has_buff(valid entity, uri)` depends only on that entity's buffs component and its `ref_counts[uri]`.
- Only the wrapped functions write those. This was checked by grep of stock, ACE 0.9.6.21b, the DLC smods and all 54
  Workshop smods (2026-11-22): no other `ref_counts` writer, nothing else patches the class, `pet_lib` or
  `check_out_random_friend`.
- Everything else is stock's code in stock's order. A NaN distance still passes, as in stock.

**Offline test** `pet_friend_scan_test.lua`. It runs the real stock `pet_lib`, the real entities.lua functions at their
own lines, and the real BuffsComponent, both under stock's class library and with ACE's version mixed in under ACE's
class library. It passes on 3 DLLs.
- A: stand-downs.
- B / C: 3,000 random town steps each. Moves, nil and NaN locations, suspended buff on / off / stacked, other buffs,
  components removed and added, citizens destroyed and added, the pet moved, friendly players changed. ~9,000 answers,
  all equal; has_buff component lookups -78 % / -76 % even with the memory dropped ~900 times.
- C also covers ACE's add_buff counting a buff whose controller destroyed itself, then the component removed.
- D: a writer that raises after a think inside it.
- E: a mod replacing `add_buff` after the wrap: stood down.
- F: verify mode. A write past the writers is found and answered as stock; without verify the same write is missed,
  as expected outside the argument.
- G: `check_if_busy` goes to stock; an invalid citizen gives the same error, or the same skip.
- H: the same id on two objects.
- 11 mutations fail it: no drop on buff writes, none on destroy / restore, no busy guard, the invalid citizen not
  asked, `<=` for the range, no re-check, no object check, `check_if_busy` ignored, memory never reset, order
  reversed, suspended not asked.

**Expected gain:** in the game the memory is dropped only when the suspended buff changes (dispatch quests,
multiplayer disconnects) or a creature with buffs dies, so nearly every answer is remembered: roughly half of the
function's time, ~1.2 ms per tick at 4x on the 405 town. Not measured in game yet. Check it with one "on" scale run
(log `pet_friend_scan: patched code is running ...`, then the 20,000-call count line) and one verify run.
The rest stays O(pets x citizens): `is_valid`, the location and the distance per citizen.

Game log lines to check: `stonehearth_expanded_aifix: ipf_lease_index: applied` / `... patched code is running` (same for
`task_listen_index`); hook.log
`ai_rp (compound-action placeholder replacement): ON|VERIFY`.

## 5. Test plan (when game tests are un-paused)

1. One correctness run on the 100 save: `ai_rp=2` + `mods\stonehearth_expanded_aifix` deployed with `mods.stonehearth_expanded_aifix.verify=true`.
   Pass: `ai_rp_mismatches 0`, verify log lines with 0 missing / extra / late, 0 script errors.
2. One plain "on" run per save (100 and 200; `ai_rp=1`, mod deployed, verify off) compared with the best-config runs
   (100: 17.90 t/s, 20261118_034913; 200: 16.52 t/s, 20261118_040916) and the base game (15.31 / 12.71 t/s).
3. Deploying `mods\stonehearth_expanded_aifix` to the dev copy changes every chat's benchmarks: coordinate, and remove it after.
