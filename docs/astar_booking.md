# A* work booking (`astar_log_book`, 2026-11-19)

Diagnostic only, with `astar_log`. No engine state is changed. Branch `astar-booking`.

## Why
The old booking added each A* Work slice's time to the pathfinder's open segment *after* the slice returned. A search that
ends inside a slice runs its outcome handler there:
- OnSolved / OnExhausted call the Lua callbacks;
- the AI's next think steps run inside them;
- they often end with `pathfinder:destroy()`.

So the end of every finished search went to the *next* segment, mostly as `destroyed_mid_search`. The evidence is in the
MT A* chat note `cancelled_destroyed_reading.md`: destroyed entries = 82-93 % of the finished searches in 9 runs, at
0.5-0.77 ms each against a ~40 µs typical slice. The old "24 % cancelled + destroyed" was therefore half end slices.

## New booking (`astar_log_book=1`, off by default; needs `astar_log`)
Run: `bench_run.ps1 -Name abook_100 -SaveId 1794936544755 -Set "astar_log=2,astar_log_book=1"` (from main once merged).

A slice of pathfinder P is split:

| Part of the slice | Booked to |
|---|---|
| Up to an outcome of P outside a handler (solved, any exhaustion, an acting restart) | the segment that just ended, before it is charged (`part_ms`) |
| The outermost outcome handler inside the slice (any pathfinder) | the handler columns of its outcome kind, not to any segment |
| The rest, after an outcome of P with no node popped after its handler (the search did not go on) | that outcome's `tail_ms` (added to its `work_ms`) |
| The rest otherwise | the open segment (search work, as before) |

All times are exclusive: nested jobs keep their own time.

## Output
- **hook.log:** a line `A* attribution booking: astar_log_book=1 ...`.
- **astar_outcomes.tsv:**
  - a `# booking:` line with a balance check: slices = outcomes + handlers + open segments, with the difference in ms;
  - new columns at the end of every kind row: `handler_n handler_ms handler_pct handler_avg_ms part_n part_ms tail_ms`;
  - a new row `outcome_handlers`;
  - `work_pct` is now a share of outcomes + handlers.
- **astar_sites.tsv:** `handler_n handler_ms tail_ms` before the `site | name` column. `work_ms` no longer holds handler time.
- **astar_history.tsv:** `handler_n handler_ms` before `action`. `pathprobe_sum.ps1` reads columns by name, so it is not
  affected.

## Comparing with old runs
`astar_log_book=0` (the default) gives the old booking exactly, with a `# booking: astar_log_book=0` line and no balance
check. Use it to compare against runs made before 2026-11-19.

Most counts stay the same: solved, the exhaustion kinds, and restarts. Two can move:
- `destroyed_mid_search` n drops. It counts only a non-empty open segment, and the end slice no longer opens one.
- Some `cancelled` become `ended_after_solve`. A destination removed after a solve, with no search work in between, is no
  longer counted as a cancel just because the end slice was booked late.

## What the first run should show
- `destroyed_mid_search` ms drops to near zero: only chase_entity and the trapping action destroy running searches.
- `solved` (plus its tail) and `cost_bound` rise.
- `outcome_handlers` comes to about 3 ms per tick on the 100 save, about 57 s per 15 min, if the reading is right.
- `cancelled` may drop a little. Under the old booking, a solve whose destination was removed later, outside the
  handler, had its whole end slice booked as cancelled.
- The balance diff stays near 0.

## First run: abook_100 (run `20261119_171657`)
100 save, 15 min, merged main build, `-Set "astar_log=2,astar_log_book=1"`. 19.40 ticks/s, 0 asserts.

**The booking is right.** Balance: slices 351,244.2 ms = outcomes 287,372.8 + handlers 63,812.0 + open segments 59.4,
diff -0.08 ms.

Per tick, against the closest old-booking run (`20261118_195820`, same save, 15 min, 19.44 ticks/s):

| kind | old booking (195820) | new booking (171657) | share of A* job time (new) |
|---|---|---|---|
| solved | 9.82 ms | 9.32 ms | 47.8 % |
| solved handlers (OnSolved + its Lua) | (in destroyed) | 3.44 ms | 17.7 % |
| cancelled (the real waste) | 4.20 ms | 3.84 ms | **19.7 %** |
| cost bound (+ handlers) | 1.86 ms | 2.08 ms (+0.09) | 10.7 % (+0.4) |
| restart acted | 0.67 ms | 0.61 ms | 3.1 % |
| destroyed mid-search | **3.17 ms** | **0.00 ms** (2,025 entries, 0.5 ms) | 0.0 % |
| all outcome handlers | - | **3.54 ms** (120,132, avg 0.53 ms) | 18.2 % |

- **The old "destroyed" row was the handlers.** The handlers' 3.54 ms/tick replaces the old 3.17 ms/tick of destroyed
  time.
- **The end slice of a solved search** splits as:
  - the search part up to the solve: avg 39 µs (4,213 ms over 107,956), a typical slice;
  - the handler: 0.575 ms;
  - the tail after it: 2 µs.

  So about 93 % of what the old booking called the end slice is the handler (575 of ~616 µs): the AI's Lua run
  inside OnSolved.
- **9,328 solves have no slice part and no handler.** They happened outside an A* Work slice, so neither booking counts
  any job time for them.
- **Corrected shares on the 100 save:**
  - solved + its handlers 65.5 %;
  - cancelled 19.7 %;
  - cost bound 11.1 %;
  - restarts 3.1 %.

  The roadmap's "24 % cancelled + destroyed" becomes 19.7 % cancelled here; earlier 100-save runs ranged 12-21 %.
- **The handlers' 3.5 ms/tick is AI Lua in the job phase.** The Lua sampler records only in the update phase, so no Lua
  profile has seen it yet.

## Job-phase Lua: `job_lua_diag` (built 2026-11-19, off by default)
Shows which Lua makes the 3.5 ms/tick of A* handlers, and any other Lua that native jobs call: item finder found /
reappraise / exhausted callbacks, spatial-cache filters, and so on. The Lua sampler records only inside the Lua update,
so none of this appeared in `lua_funcs_all.tsv`.

**How it works:**
- Every luabind pcall (0x10D6240, the hook shared with `pcall_reuse` / `phase_diag`) made in the job phase while a job's
  Work runs counts as job Lua. The outermost one is timed per job type (innermost running job, from the job hook) and
  callee (Lua function, named by source and line).
- The Lua sampler also records inside that call. Its clock starts at the call, so native search time before it is never
  charged to Lua. The time after the last sample goes to `<after last Lua sample>`.
- Observe only: same calls, same arguments, same order.

**Output:**
- `job_lua_callbacks.tsv`, every minute: per job a `#total` row (Lua ms/tick against the job's exclusive ms/tick), then
  callbacks by time.
- `lua_stacks_jobs.tsv` / `lua_funcs_jobs.tsv`: like `lua_*_all.tsv`, with keys `<job> | <stack or function>`.
- hook.log: one install line.

**Needs:** `jobs=1`; `sampler=1` for the stacks (both are defaults).

**Run:** `-Set "job_lua_diag=1"` (with `astar_log` or without). On the 100 save, the A* row should show about
3.5 ms/tick of Lua.

### First run: jobdiag_100 (run `20261119_232649`, 100 save, 1x, 15 min, main ec30fa4)
19.47 ticks/s, 0 asserts, no script errors.

**4.65 ms/tick of Lua runs inside job Work.** None of it appeared in any Lua profile before.

| job | Lua ms/tick | of the job's ms/tick | calls/tick | top callee |
|---|---|---|---|---|
| A* | 3.23 | 20.18 (16 %) | 11.3 | `astar_search.lua:102` (solved callback): 2.92 ms/tick, 5.07/tick, **576 µs each** |
| ItemFinder | 1.02 | 2.06 (50 %) | 27.5 | `item_search.lua:120` (found, per candidate): 0.85 ms/tick, 48 µs; `:153`: 0.17 |
| SpatialCacheFiller | 0.39 | 0.84 (47 %) | **368** | ACE `periodic_interaction_current_action.lua:38` 108/tick; ACE `restock_director.lua:1146` + `:1231` 41/tick, 0.13 ms/tick (one call took **62 ms**) |

**What this confirms:**
- The solved callback's 576 µs equals abook_100's OnSolved handler (575 µs), so the two tools agree.
- The fill jobs' reconsider and add checks are Lua filter calls, at about 0.7-3 µs each. They are not answered by a native
  cache (spatial_cache_filler.md, open point).

**Inside the A* callbacks (sampler):**
- 44 % falls after the last sample. Calls are ~0.58 ms and the sampler records at most every 0.25 ms; that part is short
  Lua and C functions called from it.
- The sampled 56 % is flat; the top function is 0.095 ms/tick:

| group | share of sampled |
|---|---|
| AI framework: stonehearth_expanded aifix `destroy` / `_start_stop_thinking` / `compact`, `ai_service` `is_compound_action`, tasks, ai_component | ~27 % |
| actions: stock (`pickup_item_type_from_storage`, `find_path_to_reachable_entity`, `goto_entity_in_storage`, ...) and ACE (`restockable_item_into_backpack`, `pickup_item_type`, follow_path patch) | ~25 % |
| radiant helpers: class creation `commons.lua:15`, effects, log-level checks, `util.size`, entity queries | 12 % |
| pathfinder plumbing: `remove_destination` (one call 17 ms), `set_current_path`, new searches | 10 % |
| leases | 6 % |
| timers | 3.5 % |
| item-finder teardown | 3 % |

**Reading:**
- A solved path continues the AI's decision chain: the path is set, the next action starts thinking (leases, new
  searches, effects, timers), and the old searches are torn down.
- So 576 µs per solve is the cost of one AI step, not one hot spot.
- Cuts are per-call framework costs, mostly in the AI chat's area: aifix teardown, `is_compound_action`, log-level
  checks in hot paths.
- Two spikes are worth a look:
  - ACE's restock predicate: one filter call took 62 ms;
  - `remove_destination`: one call took 17 ms.

**`job_lua_diag=2` (fine sampling, added after jobdiag_100).** With mode 1, the sampler records at most every 0.25 ms,
so short calls go mostly unsampled:
- item finder callbacks average 48 µs, and 93 % of their time fell after the last sample;
- the A* solved callback lasts ~0.58 ms, and 44 % of it fell after the last sample.

Mode 2 samples at every count-hook event (every 1,000 Lua instructions, a few µs to tens of µs) inside job-phase pcalls
only. The update-phase sampler keeps its 0.25 ms. The extra stack walks cost a few µs each, a little more job time in a
diagnostic run.

**My half of the jobdiag_100 split (AI chat: the AI chain; MT A* chat: astar_search plumbing and item_search):**
- **The 17 ms maxima are GC.** `remove_destination`'s 17 ms max, and the 15-22 ms maxima of a dozen unrelated functions
  (`lease_component:57` 21.9, `add_destination` 16.3, `_start_pathfinder` 15.5, `log.lua info` 15.4, ...), are Lua GC
  atomic steps landing in job-phase Lua. The server state's atomic() averages 13.3 ms, max 24.9 ms, in this run's
  hook.log. Not plumbing cost.
  - Side finding for the GC / memory chat: an atomic step inside a job-phase slice runs past the job deadline. The job
    guard cannot stop a slice that has already started.
- **astar_search plumbing** is ~10 % of the sampled A* callback Lua (~0.2 ms/tick). The one exact cut seen so far:
  stock evaluates log arguments while the log level is off. That is `tostring(path:get_destination())` per solve,
  `tostring(solved_cb)` per add and remove, and `set_prefix` / `get_id()` / `get_name()` per new search. Estimate below
  0.1 ms/tick: not worth a patch yet.
- **item_search.lua:120 `found()`** (48 µs, 17.8 per tick): one `can_acquire_ai_lease` in `found()`, another per found
  callback in `_call_found_cb`, then the callbacks (ACE rating, eating quality, storage best-item). The breakdown needs
  mode 2.

**GC split (added with mode 2).** The source-built `lua-5.1.5.dll` counts its own atomic() ticks per Lua state
(`radiant_gcstats`).
- `job_lua_diag` reads that count, summed over the server thread's states, around every job-phase pcall and between
  samples.
- Atomic time between two samples goes to `<job> | <Lua GC atomic()>`, not to the function sampled next. So function
  maxima no longer contain GC pauses.
- `job_lua_callbacks.tsv` gets `gc_atomic_ms` / `gc_atomic_ms_per_tick` per callee, and a "GC atomic()" figure in each
  job's `#total` row.
- With the original dll the split is off, and the `#all` line says so.
- This tests the "17 ms remove_destination = GC" reading directly: `remove_destination`'s max should fall to well under
  1 ms, and the GC row should hold the 13-25 ms pauses.

### jobdiag2_100 (run `20261120_023641`, `job_lua_diag=2`, main 10c7121, 100 save, 15 min)
19.48 ticks/s, 0 asserts. Job-phase Lua per tick: A* callbacks 3.58 ms, ItemFinder 1.02 ms, fill filters 0.41 ms. The
same as jobdiag_100.

**1. No GC atomic() runs inside job-phase Lua.**
- The GC split was on, and the reader saw the server state's atomic() cycles: by 02:38, 22 cycles, avg 27.7 ms, max
  66.9 ms.
- Yet the GC row is empty and every `gc_atomic_ms` is 0. The atomic steps run elsewhere (idle GC, the update).
- So the "17 ms remove_destination = GC atomic" reading is withdrawn.

**2. The callback time is mostly native.**
- In mode 2 one sample = at most 1,000 Lua instructions. Pure-Lua rows cost ~10 µs per sample (desires_tracker
  `get_needed_material_count` 9.8 µs, ACE eating `get_quality` 13.9 µs).
- A* callbacks: ~12,300 Lua instructions per tick, about 0.12 ms of pure Lua out of 3.58 ms (**~97 % native**). Their
  rows average 144-1,463 µs per sample.
- ItemFinder: ~13,500 instructions per tick, about 0.14 ms out of 1.02 ms (**~87 % native**). `found()` is 54.7 µs per
  call.
- The native part is C++ called from Lua:
  - new path searches (`_start_pathfinder` / `add_destination` / `find_path_to_entity`, ~105-123 µs per sample);
  - the engine's AI framework (`set_think_output`, execution frames, compound actions);
  - entity / component queries;
  - luabind dispatch.
- So the job-phase "AI Lua" of the earlier readings is really **AI work done in C++ from Lua callbacks**. Lua-side
  micro-cuts cannot reach it.

**3. `remove_destination`** averages 257 µs per sample: the engine's remove + destroy work under it. That is about
0.09 ms/tick.

**4. Rare 15-24 ms windows in about 20 job-phase rows, none in the update sampler.**
- Not GC atomic (point 1).
- One candidate is the diagnostic itself: every job-phase sample takes the global stat lock exclusively, and the 10-s
  snapshot holds it shared while it copies the profile maps. The existing job hook also takes that lock on every job
  call.
- Slow iterations do not cluster at the 10-s rhythm, but the snapshot period drifts, so that check is weak. Open.

**Next: `native_prof=4`** (built with this note). The native CPU sampler records the server thread only while it is
inside an outermost job-phase Lua callback (needs `job_lua_diag`; flag `g_jlInCall` set by `jl_begin` / `jl_end`).
- Run: `-Set "job_lua_diag=1,native_prof=4"`, 100 save, 15 min.
- Name the stacks with `tools\native_prof_names.ps1`.
- Expected: which engine functions make the ~3.5 ms/tick under the A* and item-finder callbacks.
