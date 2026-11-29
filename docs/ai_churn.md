# AI re-think churn and server data encoding (2026-11-21/22, branch `ai-churn`)

Worktree `C:\Dev\StonehearthPerf-churn`. Goal: less work per tick from (A) the AI re-thinking and (B) encoding remoted
server data for the client. Status (2026-11-22): **probe v2 runs done - churn_200 rerun (15 min) and the slow-start run
(section 5); ranking in section 6; one exact cut built: stonehearth_expanded_aifix `appeal_noop_mark` (section 7, on by default, offline
tests pass, timing run: no regression, 55.6 % of marks skipped in game). The stock appeal bug of section 9 is built as
the on by default gameplay switch `appeal_seen_items` (section 10, the user's decision 2026-11-22; offline tests pass; cost
estimate there; perf run after the play test).** Sections 2-3 are from the code and decompile; section 4 is the cut-short
first run (one minute, superseded by section 5).

## 1. Probes (observe only, off by default)

| probe | switch | output | what it counts |
|---|---|---|---|
| hook `native\hook\churn_probe.h` | `churn_probe=1` | `churn_ai.tsv` (+ `churn_ai_mNNN.tsv` per minute) | RestartThinking 0x103A7E0 per (frame activity, reason), self / incl time; the priority cull 0x1029810 per (caller, activity, candidate) with the class of each pass; IsUnitBetter 0x102C830 outcomes by the unit's last cull class; slow start 0x101FB20 and StartThinkingOnPotentiallyBetterUnits 0x1059F00 calls; engine-vs-probe mismatch counts for both checks (validates the reading below) |
| hook | `remote_probe=1` | `remote_probe.tsv` (+ per minute) | DataObject::SaveValue mode 2 encodes per DataStore controller (count, time, bytes = ByteSizeLong of the cache, same size as the object's previous encode); DataStore modify 0xAB7290 (every Lua `mark_changed` / `modify`) per controller and per Lua call site |
| Lua mod `mods\stonehearth_expanded_churnprobe` (dev only) | deployed by `tools\churn_probe_run.ps1` for the run | `churnprobe:` lines in stonehearth.log every 60 s | per Lua action type: think sessions, start_thinking / stop_thinking / TaskAction `_start_stop_thinking` real time, sessions thrown away without a start ("wasted"), re-thinks after a wasted session, their time |

Run: `tools\churn_probe_run.ps1 -Name churn_200` (200 save, 1x, 15 min; adds the wasted-searches probe `astar_waste_probe`
so the A* searches cancelled by AI stops come from the same run). Summary: `tools\churn_sum.ps1 -Run <run>`
(`-FromCopy N -ToCopy M` picks the per-minute copies by number, for a run cut short).

**Lua probe v2** (branch ai-churn, after the cut-short run; same switch-free dev mod):
- `self` lines / `self_us` in the tot line: **exclusive** time per action (minus the probe-timed calls nested inside).
  The v1 times are inclusive - a task's or parent's start_thinking contains its children's - so v1 sums double count
  (section 5's "wasted 8.0 ms/tick" is such a sum).
- `flip` lines: every TaskAction `_start_stop_thinking` classified by `_thinking` before / after and its origin: engine
  start, engine stop (inside that instance's stop_thinking), **task stop** (a task event: the task refused it, e.g. max
  workers), **task re-think** (started again after a task stop with no engine call in between), no-op (time = the check).
- `appeal` line: AppealComponent `_sample_environment` calls (each ends in `mark_changed()`), how many left
  `last_sample` unchanged, how many changed nothing it marks (last_sample, effective_appeal, last_adjust_timestamp,
  unseen flag, number of discovered flags).
- Every probe hook, its stats key included, runs inside pcall (a probe failure never becomes an error of the game's call).

Offline tests (both Lua DLLs, `C:\Dev\Stonehearth\x64\lua-5.1.5.dll` and `.original.dll`):
- `tools\luarun\tests\churnprobe_test.lua` (real stock ai_component.lua 404-426): 200 seeds x 3,000 ops, 439,652 calls,
  22,152 errors passed through, 0 differences, act + self + tot lines equal the model; mutations drop_returns /
  no_rethink / double_count fail.
- `tools\luarun\tests\churnprobe_flip_test.lua` (real stock task_action.lua, appeal_component.lua, ai_component.lua
  404-426; world A without / world B with the probe; frame stubs nest task events and engine stops, throw errors):
  200 seeds x 3,000 ops, 39,352 errors passed through, 183,518 task transitions (28,291 task re-thinks), 51,969 appeal
  samples (11,105 no-op), 0 differences; flip / self / appeal lines equal models built from world A (the appeal model
  compares the whole `_sv` deep); every class exercised (coverage check); mutations flip_no_task / in_stop_never /
  self_no_child / appeal_any fail. ACE 0.9.6.21b patches neither TaskAction nor AppealComponent, so the stock files
  are the ones the game runs.

## 2. How the engine culls and restarts (decompile, execution_frame.cpp)

- **The priority cull (0x1029810, "may be better" / "cannot better"):** while a frame runs an active unit (frame +0x98),
  a candidate unit may (keep) think(ing) only if its action's static **max** utility (action vfunc +0x18) is greater
  than the active unit's action's static **min** utility (+0x10). Frame flag +0x318 skips the test. Callers: new_action,
  StartThinkingOnPotentiallyBetterUnits, stop_non_active_units, stop_thinking_from_started. So an active action with a
  wide range (min far below its current utility) lets almost every candidate think, which is the forum's point (t/40239/225).
- **IsUnitBetter (0x102C830):** a ready candidate replaces the active unit only if its current utility
  (unit +0x24 + unit +0x100, clamped 0..1; 0xF63FC0) is greater. Callers: unit_ready_from_{thinking, running, started,
  ready}, RestartThinking, slow start.
- **Slow start (`mods.stonehearth.enable_ai_slow_start`, default off, read once, cached in DAT_182400be0, by the frame set-up function 0xFFD8F0, which also sets frame +0x281, `_global_010.c:59491`):** for
  frames whose activity is in `ai.SLOW_START_ACTIVITIES` (stock constants: `stonehearth:simple_labor`,
  `stonehearth:mining`; frame flag +0x281) RestartThinking "fast starts" the previously chosen unit and queues the rest
  (frame +0x300..+0x308, "remaining N units will be slow started"). A deferred callback (std::function -> 0x101FB20) then
  starts one queued unit per call, and **drops the whole queue as soon as a queued unit is not better than the active
  one**. So it cuts how many units think at once; the cost is a bias to the previous choice. Behaviour change: opt-in,
  measured, then the user's play test.

### Static priority ranges (stock + Workshop ACE 0.9.6.21b, `X.priority` of every action / task group)
646 actions; 111 have a `{min, max}` range. The wide ones, by frame:
- `stonehearth:work` (job work): ACE job_placement `{0.40, 0.93}`, stock placement `{0.40, 0.93}`, ACE herding
  `{0.24, 0.82}`, ACE repairing `{0.25, 0.8}`, ACE planters `{0.4, 0.84}`, build `{0.36 / 0.40, 0.56}`, farming
  `{0.48, 0.56}`; fixed ones from 0.08 (simple labor dispatcher) to 0.93.
- `stonehearth:simple_labor`: restock `{0.2, 0.7}` (stock + golem), clear / harvest `{0.6, 0.8}`, ACE harvest_* `{0.7, 0.8}`,
  mining 0.4.
- `stonehearth:top`: basic needs `{0, 0.3}` (ACE `{0.21, 0.3}`), conversation / traveler / merchant `{0.05, 0.3}`,
  free time `{0.05, 0.1}`, work dispatcher `{0.1, 0.2}`.
While a hearthling restocks (min 0.2), every simple-labor candidate with max > 0.2 passes the cull, i.e. all of them.

## 3. Leads for part B (to check against the remote_probe ranking)
- **AI loop spin counter** (`ai_component.lua:536-537`, stock; also listed as AOC E4 / V-943 - bug description only,
  no AOC code used): every AI loop turn does `spin_count + 1` and `mark_changed()`, so the whole `stonehearth:ai`
  datastore is re-encoded and sent. Readers of `spin_count` in every mod the game loads (64 smods: stock, debugtools,
  Workshop ACE, Candledark, the cy_* and other Workshop mods; plus the unpacked dev-copy mods): only
  `debugtools/ui/job_monitor/job_monitor.js:340` (a developer window: "spin:" number). The player UI and client Lua read
  `status_text_key` / `status_text_data`, which `set_status_text_key` marks itself. **Measured (section 4): every
  stonehearth:ai encode together is 0.009 ms per tick - dropped.**
- **Path preview** (`pathfinder_component.lua:293-305`, every step): read by the client's `pathfinder_renderer` trace,
  so not unread; not a cut.
- Other "changed without a change" marks (AOC E5 descriptions: appeal samples, happiness, thoughts re-added with the
  same value, timers, attributes, AI status): to be checked per call site once the run ranks them.
- Encoder cost ~1.3 % of the server thread (`multithreading_design.md:975`, client send 0x780A50 -> 0x519070, 2.3-2.4 %).
  `net_send_ms` in the hook's phase timeline is 0 (the send is not in that phase), so the probe's own timing is the number.

## 4. churn_200, 2026-11-21 20:29 (run `20261121_202912`): one clean minute (superseded by section 5)
Loaded 20:29:59, measuring from 20:30:41; at 20:31:45 the user went to the main menu and closed the game at ~20:34
(slot_queue 20:34: "the user closed the window, thinking it was their game"). Not a crash of the probes: 0 AI CHECK
failures; the 3 script errors are cy_diplomacy aliases at load and one citizen_equipment `get_id` error (Workshop mods).
Usable: the hook copies m001 -> m002 (20:30:21 -> 20:31:23, 61.5 s, **1,144 ticks, 18.6 t/s** with every probe on, vs
19.1 in segval_200, so the probes cost ~3 %), and one Lua block (load -> 20:30:59, 837 ticks, **includes start-up**, v1
inclusive times). `churn_sum.ps1 -Run ...\20261121_202912 -FromCopy 1 -ToCopy 2`.

### A. Re-think churn (per tick)
- **RestartThinking: 313.7 calls**, all "thinking from stopped". Exclusive of nested RestartThinking 10.7 ms (this
  includes the Lua start_thinking of the actions each restart starts); the outermost calls cover 33.8 ms (whole think
  trees). By exclusive time: abort_on_event_triggered 34.6 calls 0.76 ms; find_path_to_reachable_entity 7.3 / 0.75;
  reserve_entity 55.6 / 0.71; find_equipment_upgrade 0.73 / 0.70 (~1 ms each: it walks every tracked equipment piece
  with a lease check); pickup_item_type 7.7 / 0.53; mining:dig_adjacent 0.26 / 0.41 (1.6 ms each); follow_path 7.4 /
  0.35; ACE drop_off_building_material 0.57 / 0.34; find_best_reachable_entity_by_type 23.2 / 0.33; fabricate_chunk_adjacent
  0.33 / 0.32.
- **Priority cull: 352 checks**: 206 "cannot", 146 "may". Of the compared "may": 80.5 % clear (candidate max above the
  active max), 19.3 % overlap, **0.2 % below the active unit's current utility** (the only ones that think for nothing
  because of a wide range). **0 mismatches** between the engine's answer and the probe's reading of the rule in 403k
  checks.
- **IsBetter: 394.9 calls**, 0.71 not better (overlap class 0.61, below-current 0.03, clear 0.06). 0 mismatches.
- So **wide priority ranges are not the churn**: ~0.3 candidates per tick think although they cannot win, 0.7 ready
  units per tick lose. The lever "narrower priority ranges" is worth ~nothing and is dropped.
- Lua (start-up minute, v1 inclusive): 242 sessions, 66 % thrown away without a start, 157 re-thinks of the same
  instance. Top inclusive: ACE task collect_building_material 2.29 ms (1.72 in wasted sessions), find path to
  reachable entity 0.73, find equipment upgrade 0.68 (0.88 ms per session), harvest_resource / harvest_renewable_resource
  tasks ~0.5 each, execute_restock_errand 0.44. Sums are double counted (v1); the rerun has exclusive times.
- A* searches cancelled (cumulative to 20:33, ~105 s of play): 16,166 cancels holding 5,527 ms of search work;
  58 % (12,057 / 3,214 ms) are `find_path_to_entity:172` restarted from `tracefix_server:157` (a destination trace) -
  the wasted-searches chat's subject (`docs\wasted_searches.md`), not repeated here.

### B. Remoted data (per tick)
- **53.9 encodes, 0.833 ms, 42.6 KB** (~1.6 % of the tick; fits the ~1.3 % in `multithreading_design.md:975`); 69.3
  modifies (mark_changed / modify); 60 % of encodes are the same size as that object's previous one.
- By encode time: **stonehearth:appeal 12.7 encodes, 0.222 ms, 17.0 KB, 100 % same size** - sites
  `appeal_component.lua:298 < :118` (`_sample_environment` from the position trace, every 3 blocks walked: 11.2 / tick)
  and `:337 < :138` (`_update_effective_appeal` interval, 1.6); pathfinder 12.6 / 0.162 ms (path preview; read by the
  client's pathfinder_renderer, real changes); subject_matter 0.42 / 0.097 ms (4.5 KB); happiness 5.8 / 0.064 ms
  (`add_thought`: every call adds an event with a new start time, a real change); attributes 0.043; buffs 0.039;
  calendar 1.0 / 0.033 (100 % same size); lease_holder 3.6 / 0.016; stonehearth:ai 2.4 / **0.009 ms**.
- The spin_count lead (AOC E4) is inside stonehearth:ai's 0.009 ms per tick: **dropped**.
- The one exact candidate is appeal: `_sample_environment` always marks, but only `last_sample` (a float) can change
  there (plus reveals, which mark themselves). "Same size" proves nothing for floats (fixed 8 bytes), so the v2 probe
  counts the real no-change share; worth at most 0.22 ms per tick on the server (+ the client's decode and traces).

## 5. The 15-min runs, 2026-11-22 (probe v2, main 84b5044 / 7253b43, 200 save, 1x; not timing runs)
- **churn_200 rerun** `runs\20261122_002425` (00:24-00:41): 900 s window, 17,210 ticks, **19.12 t/s, server busy
  47.37 ms/t** (lua_update 14.39, jobs 23.69 of it A* 18.84, traces 3.63), 0 asserts.
- **churn_slow_200** `runs\20261122_004057` (00:41-00:57), same plus `mods.stonehearth.enable_ai_slow_start = true`
  (active: 1.28 `slow_starting_unit` calls per tick for simple_labor; user_settings restored after the run, save files
  untouched - autosave is off in the dev copy).
- Between the two runs main gained only stonehearth_expanded_bugfix `territory_batch`, off by default (7253b43 switches it on in the
  play-test script only), so the code that ran is the same.
- `churn_sum.ps1 -Run <run>` (863 s Lua / hook window, 16,465 ticks). All numbers per tick.

### A. Re-think churn (rerun)
- **RestartThinking 201 calls, 7.60 ms exclusive** (the outermost calls cover 21.9 ms: whole think trees), all
  "thinking from stopped". Top by exclusive time: find_equipment_upgrade 0.66 calls / 0.61 ms; abort_on_event_triggered
  23.4 / 0.60; find_path_to_reachable_entity 4.7 / 0.42; reserve_entity 29.2 / 0.37; find_reachable_entity_type_anywhere
  3.4 / 0.33; pickup_item_type 3.8 / 0.29.
- **Priority cull 242 passes**: may 109, cannot 133; of the compared "may" 88.0 % clear, 11.6 % overlap, **0.4 % below
  the active unit's current utility**; 0 engine-vs-probe mismatches. IsBetter 258 calls, 0.35 not better. Confirms the
  first run: **wide priority ranges are not the churn.**
- **Lua think sessions 170, of them 160 thrown away without a start (93.7 %)**, 157 re-thinks of the same instance.
  **Exclusive think time 6.04 ms, 5.55 ms of it (91.9 %) in the thrown-away sessions.** Top exclusive: find equipment
  upgrade 0.60 ms (0.66 sessions, every one thrown away, none started: ~0.9 ms per session - it walks every tracked
  equipment piece); find path to reachable entity 0.47; ACE task collect_building_material 0.40; find reachable entity
  type anywhere 0.31; find path to entity type 0.30; harvest_renewable_resource / harvest_resource tasks 0.25 / 0.24;
  reserve entity 0.24 (28.6 sessions); find best reachable entity by type 0.23; execute_restock_errand task 0.23.
- **TaskAction transitions: engine starts 23.2 (2.83 ms), engine stops 23.2 (0.63 ms), task re-thinks 0.00, task stops
  0.02, no-op calls 0.78 (0.11 ms).** Tasks refusing or re-offering a worker do not cause the churn on this save: every
  TaskAction session is started and stopped by the engine. The lever "keep a TaskAction thinking while its task is full"
  is worth nothing here - dropped.
- **A* searches cancelled** (cumulative, whole run 931 s): 65,600 cancels holding 44,660 ms of search work (~2.5 ms per
  tick). By the cancelling Lua stack:
  - 37.1 % (36,077 / 16,554 ms, 0.39 s old, 429 nodes closed on average) `find_path_to_entity:172 < :165 < :111 <
    tracefix_server:157`, the destination trace restarting the search - the wasted-searches chat's subject
    (`docs\wasted_searches.md`);
  - **28.2 % (4,917 / 12,570 ms, 3.9 s old, 2,387 nodes closed) `find_path_to_reachable_entity:95 < :111 <
    stonehearth_expanded_ace_server:408 < :426 < :429 < timer`: ACE's 5 s fabricate-chunk failsafe
    (`ai:reject('fail safe timeout hit')`) stopping a builder whose path search is still running.** That is exactly what
    PATCH 52 `stonehearth_expanded_fabricate_failsafe_wait` (on by default, play-test row 38) waits for; it was off in these runs. ~0.7 ms per
    tick of search work the patch can save;
  - 8.5 % + 8.2 % native stops (no Lua caller / engine-only stack).

### A. Slow start (churn_slow_200 vs the rerun)
| per tick | rerun | slow start | change |
|---|---|---|---|
| server busy ms (bench) | 47.37 | 46.21 | -1.16 |
| lua_update ms | 14.39 | 15.22 | +0.83 |
| jobs ms (deadline-bound, A* 18.84 -> 15.84) | 23.69 | 20.44 | -3.25 |
| traces ms / gc_idle ms | 3.63 / 1.49 | 4.21 / 2.16 | +0.58 / +0.67 |
| RestartThinking calls / exclusive ms | 201.0 / 7.60 | 191.9 / 7.52 | -4.5 % / -0.08 |
| Lua sessions / thrown away / exclusive think ms | 170.4 / 159.8 / 6.04 | 164.4 / 152.4 / 5.98 | -3.6 % / -4.6 % / -0.06 |
| priority cull passes | 242 | 253 | +4.5 % |
| A* cancels (whole run) / their work | 65,600 / 44.7 s | 72,224 / 40.8 s | +10 % / -8.7 % |
| frames > 66 ms / Lua updates >= 100 ms | 2.8 % / 119 | 3.3 % / 110 | |
Slow start works as the decompile says, but on this save it removes only ~5 % of the restarts and 0.06 ms of Lua think
time. The busy difference sits in the job phase, which is deadline-bound (its ms are the A* budget used, not a fixed
cost: `reading-jobs-ms-per-tick`), and one run each cannot separate 1 ms from run-to-run spread. **Not worth a
behaviour change (it biases the AI to its previous choice): dropped, no play test proposed.**

### B. Remoted data (rerun)
- **45.5 encodes, 0.747 ms, 36.9 KB**; 60.6 modifies; 63.5 % same size as that object's previous encode.
- pathfinder 9.81 encodes / 0.176 ms / 8.2 KB (path preview, client-read, 6 % same size: real changes); **appeal 9.53 /
  0.164 ms / 12.8 KB (the most bytes), 100 % same size**; subject_matter 0.20 / 0.090 ms / 4.2 KB; happiness 5.91 /
  0.066 ms; attributes 0.047; buffs 0.042; calendar 1.0 / 0.033.
- Appeal sites: `appeal_component.lua:298` (`_sample_environment`) 8.03 marks, `:337` (`_update_effective_appeal`) 1.55.
- **Appeal samples: 7.90 per tick (0.46 ms each tick including the item query); 61.3 % leave `last_sample` unchanged,
  and the same 61.3 % change nothing in the datastore** (v2's model compares the whole `_sv`). So ~4.8 of the 9.5 appeal
  encodes per tick re-send identical bytes: section 7.

## 6. Ranking (15-min rerun)
1. **Thrown-away think sessions** (A): 160 per tick, 5.55 ms exclusive Lua + most of RestartThinking's 7.6 ms engine
   time. Engine-driven (0 task re-thinks): the AI lets candidates think in parallel and stops the ones that lose or
   whose parent restarts. **No exact cut.** Both behaviour levers are measured and dropped (slow start: -5 % restarts;
   TaskAction-while-full: nothing to save). Open follow-up: find_equipment_upgrade (ACE) costs 0.6 ms per tick in
   sessions that are always thrown away (~0.9 ms each); an exact speed-up of its start_thinking would go in
   stonehearth_expanded_ace.
2. **A* search work cancelled** (A, ~2.5 ms per tick): 37 % destination-trace restarts (wasted-searches chat), **28 %
   ACE's fabricate-chunk failsafe - PATCH 52 `fabricate_failsafe_wait` targets it** (play-test row 38).
3. **Appeal no-op marks** (B): built, section 7. Expected ~4.8 fewer encodes, ~0.08 ms and ~6.4 KB per tick on the
   server (+ the client's decode); below a timing run's spread, the fix's log line gives the in-game share.
4. Dropped: narrower priority ranges (~0), spin_count mark (0.009 ms), slow start, TaskAction-while-full, the other
   remote sites (real changes or client-read).

## 7. stonehearth_expanded_aifix `appeal_noop_mark` (exact; on by default since 2026-11-22 (was opt-in until measured))
Switch `"mods.stonehearth_expanded_aifix.appeal_noop_mark": true` (bench_run `-AiFixMods "appeal_noop_mark=true"`); baked with
stonehearth_expanded_aifix into stonehearth.smod (the dev mod copy works too). Code and the full argument:
`mods\stonehearth_expanded_aifix\stonehearth_expanded_aifix_server.lua` (FIX appeal_noop_mark).
- The stock `_sample_environment` (appeal_component.lua:294-309) with one change: its `mark_changed()` is skipped when
  (a) the new sample is the same number as `last_sample` (and the same sign of zero; NaN never equal) and (b) no other
  class function ran on the instance since this function's last mark (the 8 class functions that write `_sv` or mark
  clear a flag on entry). (c) The 4 that write without marking (initialize, activate, generate_item_preferences,
  set_item_preferences) mark first if a skip is pending: stock's skipped mark might still hold the datastore dirty in
  that tick.
- Exact: nothing outside the class writes appeal `_sv` (stock, ACE 0.9.6.21b, DLC smods, our mods, the cy_* mods:
  grep), so under (a)+(b) the last encode already carries the current content. (c) can only send a write sooner than
  stock, and only when those 4 run on a hearthling that has already sampled - stock and ACE call them while an instance
  is created or before the hearthling is in the world (game creation, the embark roster's regenerate_stats, new
  citizens, a traveler's new component), so in the game it does not fire; the fix logs its count ("pending marks").
- Readers of the remoted datastore: only the citizen character sheet (stock and ACE; observers draw from the values;
  the seen command runs on a tab click, not per update). No server or client Lua traces it.
- Applies only if the class's 21 functions are the stock ones (names + line spans), none added; stands down with AOC.
  Logs `appeal_noop_mark: N samples, M marks skipped (x %), P pending marks` every 50,000 samples.
- Found on the way: the open stock bug in section 9 (not changed).
- **Offline test** `tools\luarun\tests\appeal_noop_mark_test.lua` (real stock appeal_component.lua twice, each in its
  own environment; the real stonehearth_expanded_aifix_server.lua as the baked copy): A off by default; B stand-downs (AOC, moved
  file, extra function, no class); C every seed twice - C1 with the game's call pattern (client copies EQUAL at every
  tick end, 0 pending marks), C2 with any call pattern (a copy may be ahead of stock's, never behind) - after every op
  the server `_sv`, every side effect and the op's result are the same. Ops: moves, items (ids 1-4 too, so the ipairs
  paths run), appeal values (0, -0 via a negative bonus, NaN), intervals, cache clears, conversations, recipe reveals,
  the seen command, set / generate preferences, thought calls, readers, timers, destroy with late samples, injected
  errors. **PASS on both DLLs: 200 seeds x 3,000 ops x 2 modes, 170,560 samples, 84,456 tick ends, 99,235 errors passed
  through, 20,842 marks skipped, 0 failures**; coverage: 28,611 same-value samples on untouched instances (skipped), and
  same-value samples that had to mark after every writer (set_item_preferences 2,236, generate 1,565, reveal 3,512,
  effective update 8,409, seen command 4,298, initialize / activate 8,253), 142 -0 after +0, 28,674 NaN; C2: 1,359
  pending marks, 460 tick ends ahead, none behind. Mutations no_untouched (751 failures), no_zero_sign (23), no_pending
  (82), gap_generate (36), gap_set_prefs (129) all FAIL.
  Usage: `luarun.exe <dll> appeal_noop_mark_test.lua <stock appeal_component.lua> <stonehearth_expanded_aifix_server.lua> [seeds]
  [ops] [mutation]` (stock file from the game's stonehearth.smod).
- The other stonehearth_expanded_aifix tests pass on the changed file (ai_position_check, door_frc_guard, ipf_lease_index,
  task_listen_index, task_wait_wake, think_output_probe, path_tostring_cut).

### Timing run, 2026-11-22 01:56 (`runs\20261122_015603`, main ace0ccd, aifix re-baked)
`bench_run -Name appeal_200 -SaveId 1794936607895 -MeasureSeconds 900 -AiFixMods "appeal_noop_mark=true"`, 200 save,
1x, 900 s, MEASURING. Reference: the AI chat's aicut_off_200 of the same night (same build and mod set, the switch off;
segval_200 lacks the new defaults calloc_fast and sstr_memo).

| per tick | base game (hcprobe2_vanilla_200, 20261119_113503) | aicut_off_200 (20261122_013826) | **appeal_200** | change |
|---|---|---|---|---|
| ticks / s | 12.94 | 19.14 | **19.10** | -0.04 |
| server busy ms | 75.96 | 47.75 | **47.15** | -0.60 |
| lua_update ms | 25.62 | 14.60 | 14.84 | +0.24 |
| jobs ms (deadline-bound) / A* direct ms | 38.65 / 16.91 | 23.70 / 18.60 | 22.42 / 17.46 | -1.28 / -1.14 |
| lua_traces ms | 4.41 | 3.78 | 4.08 | +0.30 |
| physics / gc_idle ms | 5.73 / 0 | 2.58 / 1.38 | 2.62 / 1.69 | |
| frames > 66 ms / Lua updates >= 100 ms | 15.9 % / 214 | 3.0 % / 113 | 3.1 % / 114 | |
- In game: `appeal_noop_mark: applied` (both server Lua loads, as for every aifix fix), first skip logged; at 150,000
  samples **83,466 marks skipped (55.6 %), 0 pending marks** - (c) never fired, as the call-site analysis says. 0
  asserts.
- **No regression; the gain is below the spread**, as expected (~0.08 ms and ~6 KB per tick): every difference above
  is within what aicut_on_200 / aicut_off_200 differ by (busy 0.18, lua_update 0.64). Exact, play-test row 84; can
  become a default after the play test.

## 8. Next
1. Done: merged (main 7e879c0), play-test row 84 (2d2fcf9), timing run above.
2. PATCH 52 `fabricate_failsafe_wait`: these runs give it a number (~28 % of the cancelled A* work, ~0.7 ms per tick).
3. Follow-up (ACE, exact if possible): find_equipment_upgrade's start_thinking, 0.6 ms per tick, always thrown away.
4. `docs\aoc_vanilla_bugs.md` row E5 ("marked changed when nothing visible changed"): its appeal part (V-873) is now
   covered by appeal_noop_mark; the other callers there are not.

## 9. Stock bug: seeing a liked item never reveals the preference (also with ACE; fix built opt-in: section 10)
Found 2026-11-22 while building section 7. Gameplay change if fixed: needs the user's decision and a play test.
File: `stonehearth/components/appeal/appeal_component.lua` (stock 1.1.0.949; ACE 0.9.6.21b does not patch
AppealComponent, so the game runs this code with ACE too).
- `_get_surrounding_items` (:480-513) returns a map keyed by entity id: `result[id] = item` (:496, :504).
  `get_local_appeal` (:288-292) hands it on as `items`.
- `_check_and_reveal_preferences(items)` (:458-478) walks it with `for _, item in ipairs(items)` (:465). `ipairs` stops
  at the first missing integer key, and entity ids are large numbers, so the loop body never runs (only an entity with
  id 1, then 2, ... would be seen).
  Effects:
  - a liked / loved / disliked item a hearthling walks past never reveals that preference (`_reveal_item_preference`,
    :469), so no "new preference" dot appears on the character sheet;
  - `_thought_provoking_item_uri` stays nil (reset at :463, set only at :474), so the like / love thought bubble in
    `_update_effective_appeal` (:347-373) never shows.
- `_sample_environment` (:294-309) refreshes conversation subjects with the same `ipairs(items)` (:303), so
  `subjects:add_subject` is never called from appeal sampling: what hearthlings see never becomes a conversation topic.
- Preferences are still revealed by the other paths: conversations about the item (`activate`, :147-156), recipe
  reveals (:159-163), and the default reveals when preferences are generated (:203-228).
- The aggregate appeal itself is right: `_get_aggregate_appeal_of_items` (:395-456) uses `pairs` (:405).
- Likely fix (when approved): `pairs` instead of `ipairs` at :465 and :303. Then `pairs` order decides which of several
  equal-rank items becomes the bubble's item (arbitrary), and add_subject runs for every newly seen item (more
  conversation topics, more subject_matter encodes). If it is built as a Lua replacement, appeal_noop_mark must change
  with it: it stands down as soon as any AppealComponent function is not the stock one.
- Found while building it (section 10): `pairs` at :303 alone still adds no subject. The loop adds the items that are
  not in `self._recently_seen_entities` (:304), but `get_local_appeal` has already run `_get_aggregate_appeal_of_items`,
  which puts every item into that cache (:418). The new items must be noted before the aggregate runs.

## 10. stonehearth_expanded_aifix `appeal_seen_items` (on by default since 2026-11-22, GAMEPLAY; first built opt-in on the user's decision 2026-11-22: "Build it, opt-in")
Switch: `mods.stonehearth_expanded_aifix.appeal_seen_items = true` (default off). Stock bug fix for section 9; stands down with AOC and
unless all 21 AppealComponent functions are the stock ones (names and line spans).
- `_check_and_reveal_preferences` (stock :458-478) walks the whole item map (`pairs` instead of `ipairs` at :465). Of
  several items of the highest rank (love > like; a dislike never gives a bubble) the one with the **lowest entity id**
  becomes the bubble's item, so the choice does not depend on the map's order (stock, over the ids it reached, also kept
  the first = lowest). Reveals go through the stock `_reveal_item_preference` (once per uri: the discovered flag).
- `_sample_environment` (stock :294-309) runs `get_local_appeal`'s two steps itself and notes the items that are not in
  the cache **before** the aggregate fills it; after the stock mark it calls `subjects:add_subject(uri)` for each of them
  (map order, one call per item as the stock loop would). The cache is cleared every 6-8 game hours (:122-127), so an
  item becomes a subject again when it is seen after a clear.
- Everything else is stock (aggregate, last_sample, mark, bubble timers). appeal_noop_mark works with it: both use one
  shared replacement `_sample_environment`, appeal_seen_items is applied first, and appeal_noop_mark accepts exactly its
  two functions (anyone else's replacement still makes both stand down). appeal_noop_mark's exactness argument holds
  unchanged: the new reveals go through `_reveal_item_preference` (a marking writer), the subjects are another datastore.
- Counters in `stonehearth_expanded_aifix._appeal_seen_items`, logged every 50,000 samples: samples, subjects added (and in how many
  samples), preferences revealed by sight, samples with a liked / loved item in view.
- Visible in game: the "new preference" dot and the revealed likes / loves on the character sheet (stock and ACE sheets
  read `item_discovered_flags` / `item_discovery_unseen_flag`), the like / love thought bubble (10 h cooldown), and
  conversations about the items hearthlings have seen (sentiment overrides for revealed preferences). Each new subject
  draws two numbers from the shared random generator, so later random draws shift (as with any gameplay change).

### Offline tests (`tools\luarun\tests\appeal_noop_mark_test.lua`, real stock appeal_component.lua, both Lua DLLs)
The noop test got a variant argument; S is a REFERENCE in the `seen` and `both` variants: the stock file with the
intended behaviour as a minimal, line-neutral text edit written apart from the mod (reveal pass with `pairs`, then the
bubble item from a second pass over the ids in ascending order with stock's strict `>`, new items noted before the
aggregate, subject loop with `pairs`).
- `seen`: F = appeal_seen_items alone; every side effect (reveals, overrides, subjects in order, bubbles, thoughts,
  timers, errors), the server `_sv`, the client copies at every tick end and the mark count EQUAL the reference.
- `both`: F = both switches; appeal_noop_mark's C1 / C2 checks against the reference.
- D (directed, every variant): with the switch on (alone and with appeal_noop_mark) a liked chair in view is revealed
  once (override, flags, unseen dot), the bubble's item is the chair and the like bubble shows it, a loved statue coming
  into view wins, each new item becomes a subject once and again after a cache clear, the counters match; 60 tie cases
  (two loves or two likes, fillers, both insertion orders): the lower id. Stock (off): no reveal, no bubble item, no
  subject, no bubble.
- B: off by default; stands down with AOC, a moved file, an extra function, no class, and another mod's
  `_check_and_reveal_preferences` / `_sample_environment` / `get_local_appeal` (appeal_noop_mark then stands down too).
- **Results 2026-11-22 04:14** (both DLLs, `lua-5.1.5.dll` and `lua-5.1.5.original.dll`): `seen` and `both` 100 seeds x
  2000 ops x 2 modes: **PASS, 0 failures** (59,464 samples; both: 97,488 subjects added, 5,748 reveals by sight, 10,527
  samples with a liked / loved item in view, 2,438 equal-rank ties between different uris, 7,434 marks skipped, 442
  pending marks in C2). `noop` 200 x 3000 on the restructured code: PASS with the same numbers as before the change
  (170,560 samples, 20,842 skipped). Mutations (20 x 1000, each fails in D and in C alone): `seen_ipairs`,
  `seen_no_new`, `seen_new_after` (pairs alone), `seen_no_tiebreak` all FAIL; `seen_noop_reject` FAILS in B.

### Cost estimate (offline; measured in the perf run after the play test)
200 save numbers from section 5B: 7.9 appeal samples per tick, 0.46 ms per tick for them (58 us per sample with the
item query); subject_matter today 0.20 encodes, 0.090 ms, 4.2 KB per tick = **0.45 ms and ~21 KB per encode**.
- Reveal loop: one more `get_uri` engine call per item in view per sample (the aggregate already makes one), ~1 us each
  (luabind, `lua_native_ports.md`). With 10-40 items in view: **0.08-0.3 ms per tick**. Reveals and bubbles are rare
  (12 preferences per hearthling in stock, bubble cooldown 10 game hours).
- add_subject (Lua): `tools\luarun\tests\subject_cost_bench.lua` on the real stock subject_matter_component.lua: 0.93 us
  per call for a new subject (2 random draws), 0.43 us for an active one, 0.60 us for an inactive one (drift), without
  the engine calls it makes in game (rng, mark_changed): a few us per call in game. Small next to the encodes.
- Encodes: every sample that adds a subject marks the hearthling's subject_matter datastore, and the engine encodes it
  whole at the tick end (at most once per hearthling per tick). Extra encodes = p x 7.9 per tick, where p is the share of
  samples that see an item new since the cache was cleared. p is not known offline (it depends on how far hearthlings
  walk from what they saw in the last 6-8 game hours); the switch logs it ("subjects added (in N samples, x %)"):

  | p | extra encodes / tick | ms / tick | KB / tick |
  |---|---|---|---|
  | 5 % | 0.4 | 0.18 | 8 |
  | 15 % | 1.2 | 0.53 | 25 |
  | 30 % | 2.4 | 1.07 | 50 |

  (For scale: all remoted data together is 0.75 ms and 37 KB per tick today, section 5B.)
- Memory and saves: subject tables keep one entry per uri seen, for good (stock has no removal). Offline: ~450 B of Lua
  heap and ~210 B of JSON per entry. 200 hearthlings x 50-150 uris: **4.5-13.5 MB of heap, 2-6 MB more in the save**, and
  each subject_matter encode gets ~4 us longer per entry (at the measured ~21 us per KB).
- If the perf run shows a cost: the reveal loop's extra `get_uri` could be skipped for items whose cache entry
  (written by the aggregate in the same sample) has no preference, while the preference table is still the one the
  cache was filled with (exact under appeal_noop_mark's argument: preference tables are not written after they are
  set). Nothing exact cuts the encodes; reveal + bubble without the subjects would be a split switch
  (a user decision).

### Play test 2026-11-22 (dev copy, `stonehearth.log`): rates, and the user's notes
The user: "Maybe it updates too fast? not sure if slowing it will cost performance or gain any. If not leave as is,
remove the notification in the character sheet when opening it not when clicking the appeal tab".
- Counters at the first report (05:17:14; first sample 04:43:09, so 34 min, 24 samples per second): **50,000 samples,
  22,732 subjects added in 8,532 samples (17.1 %, 2.7 per such sample), 0 preferences revealed by sight, 119 samples
  (0.24 %) with a liked / loved item in view**; appeal_noop_mark at the same time: 52.9 % of marks skipped, 0 pending.
- What the player sees, against stock's intended rates (all the stock constants; the switch only lets the loops run):
  - Reveals by sight: none on this save. Every preferred item the hearthlings walked past was already revealed (recipes
    reveal at generation, and conversations reveal).
  - The "new preference" pip comes from the stock conversation path (`activate` :147-156): a conversation's subject is
    now often an item someone saw, and every participant with a preference for that item reveals it. The switch does not
    count these.
  - Like / love bubbles: they need a liked / loved item in view at the last sample (0.24 % of samples), show at the next
    effective-appeal update (every 10-15 game minutes) for 15 game minutes, then wait 10 game hours: at most one per
    hearthling per 10 game hours.
  - New subjects: in 17 % of samples (items not seen since the cache was cleared, every 6-8 game hours). Each such
    sample marks that hearthling's subject_matter datastore once.
- Would slower be faster? Reveals, the pip and the bubbles cost nothing measurable, so slowing them gains nothing. The
  switch's cost is the subject marks: about 4 extra subject_matter encodes per second on this save (~0.2 per tick, roughly
  0.1 ms per tick at the 200 save's encode size), and with the same 17 % on the 200 save ~1.35 per tick, ~0.6 ms
  (estimate, table above). A slower subject refresh would save part of that, but it is a tuning change (fewer topics
  than stock's design), so **the rate stays as it is** (the user: "if not leave as is"); the perf run measures it.
- Lead for later (not built): nothing in the stock or ACE UI and no client Lua reads `stonehearth:subject_matter`
  (grep 2026-11-22), so its remote encodes may be cut exactly. That needs the proof for every loaded mod and a check that
  saving does not depend on the marks.
- The pip: built as ACE UI PATCH 72 `appeal_seen_on_open` in stonehearth_expanded_ace (`ui\expanded_ace_ui.js`;
  switch `mods.stonehearth.stonehearth_expanded_appeal_seen_on_open = 1`, default off). The game uses ACE's character sheet (ACE
  overrides stock's file), so the fix lives there; without ACE (stock sheet) it is not covered. When the sheet shows a
  hearthling (opened, or switched to another one) and the pip is on, the sheet sends the same "seen" call as the tab
  click. Updates of the hearthling shown do not clear it, so a preference revealed while the sheet stays open keeps its
  pip until the tab is clicked or the sheet is opened again. The tab click still clears. PATCH 62 `appeal_tab_click_once`
  wraps the ACE function PATCH 72 checks, so the fix framework now takes every fix's ACE prints as loaded, before any
  fix installs (no other two fixes share a class). Test `tools\luarun\tests\ace_ui_fixes_test.html` (served over http,
  run in a browser): the whole suite passes (10 cases). appeal_seen_on_open passes stock / fixed / standdown, with PATCH
  62 on in every run, and its 4 mutations fail: no "same hearthling" memo, no flag check, no observer, and the old
  print check, under which it stands down next to PATCH 62.
