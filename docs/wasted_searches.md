# Wasted A* searches (roadmap sections 2 and 3) - 2026-11-21

Question: which A* work is thrown away, who throws it away and why, and can any of it be saved without changing what the
game does (same path, same destination)? Branch `wasted-searches` (worktree `C:\Dev\StonehearthPerf-waste`).

Status: **measurement done on 200 save 1x, 100 save 1x and 200 save 4x; no exact fix exists that is worth building**. Cancels are
15-21 % of A* work; the biggest causes are stock position restarts (30-78 % of cancelled work) and ACE's 5 s fabricate-chunk
failsafe (20-33 % on the 200 save). Exact reuse of thrown-away work is worth at most ~3 % of A* work. Numbers: section 3.

## 1. What was built: `astar_waste_probe` (observe only, off by default)
Hook switch `astar_waste_probe=1`, needs `astar_log=2` (best with `astar_log_book=1`). Code: `native\hook\astar_waste.h`
(engine glue) + `astar_waste_core.h` (logic, shared with the offline test). Output `astar_waste.tsv` every minute; summary
`tools\astar_waste_sum.ps1 -Run <run>`.

1. **Who cancels.** At every cancel (the last destination of a running search is removed and the search did work), the hook
   records the Lua stack of the `remove_destination` call:
   - the running `lua_State` comes from luabind's `lua_gettop` (IAT hook);
   - `AStar::remove_destination 0xB4AA20` is hooked to tell Lua callers from the engine's own call in `OnSolved`;
   - up to 8 Lua frames above the pathfinder plumbing, plus up to 10 engine frames above the Lua (named offline from
     `docs\re_symbols.tsv`).
2. **Could the thrown-away work have been reused exactly?** Every ended search (cancelled, first solve, cost bound) is kept for
   30 s under the astar_log key: source entity, source cell, destination set. When a *new* pathfinder starts with that key, the
   probe checks by observation whether reuse would have given exactly what the new search does:
   - after a cancel: resume the cancelled search (park instead of drop). Exact iff, right before the new search's pop N+1,
     its pop-order hash, open-heap hash, cost bound and heap flags equal the cancelled search's state just before the removal
     (the `astar_skip_probe` test, `skip_probe_core.h`);
   - after a solve: replay the path. Exact iff the new search's first solve comes at the same pop with the same pop hash;
   - after a cost-bound failure: a failure memo. Same test at the cost-bound end.
   Interrupted comparisons are split by whether the longest common power-of-two prefix of pops still matched.
3. **Concurrent duplicates** (probe v2): a search that starts while another live search has the same key (for example
   `find_path_to_entity` and `find_path_to_reachable_entity` of one hearthling to one item from one cell: they differ in the
   engine's "managed" flag, so they are two engine searches).

Offline test `native\test\astar_waste_test.cpp`: a mini A* with the engine's field layout, worlds without / with wall changes
far from or inside the explored area. 3 seeds x 6,000 trials: **0 false "exact" verdicts in 10.9k checked**, 0 false prefix
matches. Conservative misses are expected: a cancel snapshot taken while the heap is dirty never compares equal (the engine
re-heapifies in the step, before `PopClosestOpenNode`), so the exact share is a lower bound by that much (counted in the run).

Overhead: one hash mix per pop (shared with `astar_skip_probe`), an open-heap hash per Lua `remove_destination`, a stack walk
per cancel.

## 2. Code facts that decide the designs
- `PathFinderComponent:find_path_to_entity` shares one engine A* per (start cell, managed) per entity; `AStarSearch` removes
  the last destination, then `destroy()` (`astar_search.lua:68-88, 160-169`).
- The engine drops the search state when the last destination goes (OnExhausted from `RemoveDstInternal`, then
  `ClearNodes`), and `stop()` restarts the search ("pathfinder stopped"). So a park cannot be done with the engine's own API.
- The engine never restarts on nav-grid or topology changes; only destination changes restart unmanaged searches. A running
  search uses whatever the grid holds, so a resumed or replayed search is exact only while the explored area did not change.
- `FindPathToEntity` (not thinking ahead) restarts from the new cell once the hearthling is more than 2 cells away
  (`find_path_to_entity.lua:144-168`), with no start delay. The restarted search has a new key, so nothing of the old one is
  reusable.
- "Managed" searches (`find_path_to_reachable_entity` only) ignore destination moves; unmanaged ones restart on them. So the
  two searches of a concurrent duplicate diverge after any destination change: sharing them is not exact either.

## 3. Results

### 3.1 waste_200 (run `20261121_053536`, 200 save, 1x, 15 min; main 0bc2c97 + probe; `astar_log=2,astar_log_book=1,astar_waste_probe=1`)
Health: 18.97 ticks/s, 0 asserts, frames <= 56 ms 92.9 %, A* 16.3 ms/tick, jobs 21.6 ms/tick. A* work in the whole run (load
included): 286.3 s, booking balance 0.00 ms.

**Caveat (coordinator, 2026-11-21):** a compile in another project (8 of 16 threads) may have overlapped this run (it was
reported from ~05:57; its start is unknown). The ms figures (A* work, lost work, ms/tick) may then read high. Counts
(cancels, repeats, exact verdicts) and the shares within one run are not affected. The ticks/s are in line with earlier
200-save runs (19.0-19.1), so the overlap, if any, was small. The 100-save and 4x runs come after that compile.

| A* outcome (`astar_outcomes.tsv`) | work | share |
|---|---|---|
| solved | 102.7 s | 35.9 % (+ its handlers 36.5 s, 12.8 %) |
| restart "dst inside closed bounding box changed" (item path finder restart chains) | 74.6 s | 26.1 % |
| **cancelled** | **46.8 s** | **16.3 %** |
| cost bound | 21.0 s | 7.3 % |

**Who cancels** (70,900 cancels; Lua stack found for 67,804, the other 3,096 are item path finders removing a candidate
natively):

| cause (Lua stack at the remove_destination) | cancels | work | of cancelled |
|---|---|---|---|
| **ACE's fabricate-chunk 5 s failsafe**: `fabricate chunk failsafe` timer -> `ai:reject` -> `find_path_to_reachable_entity:stop_thinking` (our copy of ACE's code, `stonehearth_expanded_ace_server.lua:270` = ACE `fabricate_chunk_action.lua:67`) | 6,262 | **15.4 s** | **33 %** |
| `find_path_to_entity` position restart: walked > 2 cells while not thinking ahead (`:165`, from the grid trace) | 36,611 | **14.0 s** | **30 %** |
| item path finder's nested A*: candidate removed natively | 3,096 | 4.6 s | 10 % |
| other `find_path_to_reachable_entity` stop_thinking: the AI tree (`task_action` / `task_group_action` / `ai_component:549/553/619`), `collect_building_material:46` 1.4 s, ... | ~4,500 | 6.0 s | 13 % |
| `find_path_to_entity` stop_thinking (ACE `execute_restock_errand_action:96` 0.8 s, the AI tree) | 7,828 | 2.4 s | 5 % |
| `find_path_to_reachable_entity` destination destroyed (`:88`) | 2,879 | 1.7 s | 4 % |

The engine side of every AI-driven stop is `execution_unit_do_stop_thinking_state 0xF5DEF0` -> `LuaAction` stop_thinking
(names from `re_symbols.tsv`). The position restarts come through the grid-location trace (`tracefix_server:157`, our
trace router) from `BoxedTraceSync<Transform>`.

**Could the thrown-away work be reused exactly?**

| reuse | same-key repeats within 30 s | exact | work an exact reuse saves |
|---|---|---|---|
| resume a cancelled search | 904 (1.3 % of cancels) | 143 | **66 ms per 16 min** |
| replay a solved path | 8,500 | 5,434 (4,626 within 2 s) | **3.0 s per 16 min (~0.17 ms/tick)** |
| failure memo after a cost bound | 225 | 25 | 0.11 s |

- Cancelled searches are almost never asked for again from the same cell: position restarts start from a new cell by
  construction, and the stopped branches are not re-thought from where the hearthling stood. **Park + resume is dead**, even
  before the engine problem (no API keeps the explored set; section 2).
- Path replay would save ~1 % of A* work, only while the explored area did not change (needs a nav-change check per
  search), and it is "path memory", which the project does not build as a trade-off. Not built.
- The solved repeats are small searches (0.55 ms each on average): the AI re-thinks the same branch from the same cell.

**Unreachable fast-fail (roadmap section 3, item 1), re-checked on this run:** the topology verdict was DISCONNECTED for
935 cost-bound failures (at most ~5.4 s of A* work, 1.9 %) but also for **4,336 searches that solved** (4.8 % of all
solves; 740 = 0.6 % on the 100 save in abook_100). This run has no split by epoch age, so how many of the 4,336 the
"epoch >= 2-3 s" guard would filter is not known. Even with a perfect guard the ceiling is under 2 % of A* work. Not built;
keep it dropped.

### 3.2 waste2_100 (run `20261121_115125`, 100 save, 1x, 15 min; main 4ebe209 hook, probe v2)
Health: 19.51 ticks/s, 0 asserts, frames <= 56 ms 97 %, A* 18.3 ms/tick, jobs 21.5 ms/tick. A* work 316.9 s: solved 52.0 %
(+ handlers 17.9 %), **cancelled 14.6 % (46.1 s)**, cost bound 13.6 %, restarts 1.7 % (bbox restarts 5.1 s: the 100 save has
few item path finder chains).

| cause | cancels | work | of cancelled |
|---|---|---|---|
| **`find_path_to_entity` position restart** | 20,949 | **36.2 s** | **78 %** |
| `find_path_to_reachable_entity` stop_thinking (AI tree, `collect_building_material:46` 1.7 s; ACE failsafe only 0.5 s) | 5,743 | 5.7 s | 12 % |
| `find_path_to_entity` stop_thinking | 4,087 | 2.2 s | 5 % |
| rest (native ipf removals, destination destroyed, ...) | | 2.0 s | 5 % |

Average age of a cancelled search (v2: only searches that took a step): position restarts 0.29 s, stop_thinking 0.4-0.9 s.

Exact reuse: resume after a cancel 167 exact = 0.11 s; **path replay 14,584 exact = 4.7 s (1.5 % of A* work)**; **failure
memo after a cost bound 798 exact = 4.4 s (1.4 %)**, all within 2 s of the previous search. Concurrent same-key duplicates:
11 starts in the whole run (negligible).

### 3.3 waste2_4x_200 (run `20261121_120756`, 200 save, **4x**, 15 min; same build)
Health: 17.99 ticks/s, 0 asserts, frames > 66 ms 10.1 %, A* 7.4 ms/tick (16.3 at 1x), jobs 12.5, Lua update 27.5 ms/tick.
A* work 113.0 s: solved 37.0 % (+ handlers 25.9 %), **cancelled 20.7 % (23.3 s)**, bbox restarts 9.6 % (10.9 s), cost bound
5.1 %.

| cause | cancels | work | of cancelled |
|---|---|---|---|
| `find_path_to_reachable_entity` stop_thinking, of it **ACE's 5 s failsafe 4.7 s (2,929 cancels, avg age 4.3 s)** | 11,729 | 9.7 s | 42 % (failsafe 20 %) |
| `find_path_to_entity` position restart | **67,635** | 6.7 s | 29 % |
| `find_path_to_entity` stop_thinking (ACE restock errand 0.6 s) | 13,555 | 2.3 s | 10 % |
| rest | | 4.6 s | 19 % |

At 4x a hearthling walks 4x as far per real second, so position restarts are 1.8x as frequent as at 1x on the same save
while each search gets only ~0.1 ms of A* before it is dropped. Exact reuse: resume 0.04 s, path replay 0.6 s, failure memo
0.02 s. Concurrent duplicates: 451 starts, all chase searches, ~0.1 s.

### 3.4 Summary
| | 200 save 1x | 100 save 1x | 200 save 4x |
|---|---|---|---|
| cancelled share of A* work | 16.3 % | 14.6 % | 20.7 % |
| largest cancel cause | ACE failsafe 33 % | position restarts 78 % | stop_thinking 42 % (failsafe 20 %) |
| position restarts, of cancelled | 30 % | 78 % | 29 % |
| exact resume after cancel (saved) | 0.07 s | 0.11 s | 0.04 s |
| exact path replay (saved) | 3.0 s | 4.7 s | 0.6 s |
| exact failure memo (saved) | 0.1 s | 4.4 s | 0.02 s |

The exact-reuse ceilings together are at most ~3 % of A* work (100 save) and need a "nothing changed in the explored area"
check per search to be safe, which the engine does not provide (it does not track nav changes for running searches). At
1x the job phase is capped and the 100 save runs at the 20 ticks/s cap, so a 3 % A* saving would buy a few more searches per
tick, not ticks. **Not built.** Base game column: not applicable (no fix was built; the probe is a diagnostic).

## 4. What is left: behaviour, not waste removal (user decisions; nothing built)
None of the big sources can be cut without changing what the game decides. Ranked by thrown-away work on the 200 save:

1. **Item path finder restart chains** (26 % of A* work): studied by the MT A* chat (`ipf_astar_waste.md` in the notes):
   exact skips 1.4 % of the lost work, and destination notifications are real region changes. Keeping the flood (re_astar_waste
   4b2) changes which item / path wins. Unchanged verdict.
2. **ACE's 5 s fabricate-chunk failsafe** (200 save: 33 % of cancelled work = 5.4 % of all A* work at 1x, 20 % = 4.2 % at 4x; 100
   save: 1 %): ACE's comment says it is there for
   think chains that stall ("probably inside pickup_item, because it's looking for a resource that no longer exists"). On a
   busy save it also fires on chains whose path search to the piece is still running, because A* is shared and slow, and it
   throws that search away. builders_idle.md saw the same from the builder side (3 % of piece searches cut, 4.91 s each).
   Candidate (ACE, so `mods\stonehearth_expanded_ace`, opt-in): when the failsafe fires while this builder still has a
   running path search, re-arm it a bounded number of times instead of rejecting. Behaviour change: a builder keeps a slow
   piece instead of retrying. The two earlier wait changes made 4x building worse (speed_scaled_waits, roadmap section 3),
   so this needs the user's go-ahead and a play test before anything is built.
3. **Position restarts** (30 % of cancelled work, 4.9 % of all A* work): stock re-searches from the new cell every 2 cells
   walked. `path_restart_scaled` (buildfix, on by default) already relaxes it above 1x. A 1x change would be AI tuning (project
   rule: not built as a trade-off).
4. Everything else is the AI dropping branches (stop_thinking from the AI tree): inherent.

## 5. Built on request (2026-11-21): PATCH 52 `fabricate_failsafe_wait` (ACE, on by default, play-test row 38)
User go relayed by the coordinator ("optimize the AI and the other bottlenecks as far as possible"). In
`mods\stonehearth_expanded_ace` only, off by default: `mods.stonehearth.stonehearth_expanded_fabricate_failsafe_wait = 1` (3 extra waits)
or the number of extra 5 s waits (2-11). When ACE's 5 s fabricate-chunk failsafe fires while a path search that the
builder started after finding the chunk is still running, the failsafe waits 5 s more, at most N times; otherwise (and
after the last wait) it does exactly what ACE does (clear_think_output, reject). A chain stuck without a running search
of its own (ACE's case) is still dropped at 5 s; a chain whose search runs but never finishes is dropped after
5 x (N + 1) s (20 s with = 1). Offline test `tools\luarun\tests\fabricate_failsafe_wait_test.lua` (real Workshop ACE
fabricate_chunk_action.lua, real stock pathfinder_component.lua / astar_search.lua): PASS on both Lua DLLs; mutations
`no_bound` and `old_counts` FAIL as they must; skip_full_chunks_test / speed_scaled_waits_test still PASS.

### 5.1 ffw_200 (run `20261121_212307`, 200 save, 1x, 15 min; main a4fc283 bake, hook 94cc57d+; PATCH 52 = 1; same probes)
Against waste_200 (`20261121_053536`, switch off, main 0bc2c97 + probe). Health: 19.15 t/s (18.97), 0 asserts, frames
<= 56 ms 95.3 % (92.9 %). Mod log: `fabricate_failsafe_wait: on (... up to 3 more 5 s waits)`, at the end of the session
"7372 extra waits so far, 1253 chunks dropped after waiting".

| | waste_200 (off) | ffw_200 (on) |
|---|---|---|
| **ACE failsafe cancels** (Lua stack through the failsafe timer) | **6,262, 15.4 s** | **875, 4.2 s** (825 at age 16.7 s = cut after all 3 waits; 50 at 4.1 s) |
| failsafe share of cancelled work | 33 % | 11 % |
| cancelled A* work (share of all A* work) | 46.8 s (16.3 %) | 37.9 s (12.3 %) |
| `find_path_to_reachable_entity:80` searches (the builder's path to the piece and others): work / cancelled / lost to restarts | 107.9 / 25.2 / 15.1 s | 92.9 / 15.2 / 7.6 s |
| searches solved (per run tick) | 90,507 (5.14) | 111,965 (6.33) |
| item path finder (`find_path_to_entity_type:96`): work / lost to restarts | 102.6 / 62.2 s | 138.2 / 97.2 s |
| cost bound | 3,645, 21.0 s | 6,396, 29.8 s |
| A* direct ms/tick (bench window) | 16.34 | 18.65 |

Reading: the switch does what it was built for. Failsafe cuts of running searches fell by 86 % (11.2 s less thrown-away
work, about 0.6 ms per tick), and the builder-side searches were cancelled and restarted less. The A* time of the whole run did
not fall: the item path finder's restart chains and the cost-bound searches grew by about 37 s. Those are other searches, not the builder's
path to the piece, and this pair spans ~16 h of main changes (0bc2c97 -> a4fc283: AOC batch 2, AI churn / PATCH 53, ...)
plus a different mod set: since the user's multiplayer test (~19:50) the dev copy's user_settings had `cy_diplomacy`
disabled, which the saves expect (load-time script errors: missing `kingdoms:enclave_*` aliases, a town_progression mixin,
ace_encounter music; also in churn_200 at 20:29, not from PATCH 52). So the run-wide A* rows are not like-for-like; the
failsafe rows are within-run counts by Lua stack and stand. One run on today's main without other probes reads 16.5-18.9 A*
ms/tick (lnverify_200 18.94, lbd_census_200 18.30, lj_t200 18.61), so the 0.6 ms saving is within one run's spread. Pinning the
item path finder growth on a cause would need an off run on the same build. Whether builders build more is not measured here (no
builder probe); that is play-test row 38.

## 6. Reachability pre-check: sized, not built (2026-11-23)
Idea (docs\scaling_study.md section 4, after Dwarf Fortress' connectivity map / RimWorld's regions): answer "can the target be
reached at all?" before A* starts, and skip searches that must fail. It is exact only if it never skips a search that
would have solved. Asked because big towns at 4x are capped by job-phase starvation (47 % of ticks get < 0.5 ms of jobs on
the 400 copy).

### 6.1 reach_400_4x (run `20261123_025537`, 400 copy 1794999000400, 4x, 15 min, `-Playtest`, stock exe, main 86c5a76)
`astar_log=2, astar_log_book=1, astar_waste_probe=1`. 14.26 t/s, A* 3.34 ms/tick, 0 asserts (scale_400_4x without the
probes: 13.89 t/s, 2.56 ms/tick). A* work over the run (936 s, load included) 41.1 s:

| outcome | n | work | share |
|---|---|---|---|
| Lua run from the solve / fail callbacks (OnSolved / OnExhausted incl. their Lua) | 94,926 | 17.2 s | **42.0 %** |
| solved (avg 0.19 ms, 203 closed nodes) | 43,463 | 8.3 s | 20.1 % |
| cancelled | 36,522 | 8.2 s | 20.0 % |
| other callers (synchronous / quick pathfinder requests) | 57,366 | 3.9 s | 9.5 % |
| restarts (2.2 s "destination inside the closed bounding box changed") | 170,990 | 3.0 s | 7.2 % |
| **failed: cost bound** (avg 2.6 ms, 1,750 closed nodes) | **174** | **0.45 s** | **1.1 %** |
| failed: open set empty (truly sealed off) | 0 | 0 | 0 % |

- Who fails: spread thin, at most 9 failed searches per hearthling in 15 min (Nunzia Traino 9, Camilla Crocetti 5, ...).
  Same key again within 5 s: 85 of 174. A failure memo would have been exact for 83 of them, which is **3.9 ms** in total.
- The engine's topology verdict at the end: DISCONNECTED for 61 of the 174 failures, but also for **886 searches that
  solved**. 2,054 solved paths cross subspace colours (4,081 edges), and 3,137 solved searches started in an uncoloured subspace.
- Cost-bound share of A* work in the other runs: 7.3-9.7 % (200 save 1x), 5.1 % (200 save 4x), 10.1 % (the user's 34-hearthling
  town, 1x), **1.1 % here**. A starved town does not reach the bound: searches get little budget per tick, and the AI drops
  them first. The cancels are mostly the AI tree turning the action away (`find_path_to_reachable_entity` stop_thinking via
  task_action / aifix `task_wait_wake`, 8,025 cancels, avg age 17 s). The path_restart_scaled position restarts are 9,302
  cancels / 0.8 s.

### 6.2 What the engine has (docs\re_astar_waste.md section 3)
- `TopologyService`, one per nav grid (`world+0x508`; ctor `0xB00430`, Work `0xB0E2D0`), colours the nav subspaces
  (`Subspace+0x18`, -1 = not coloured yet) in coloring tasks (`0xAFFC50`) that run inside the job phase.
- `AreConnected(topo, p1, p2, strict)` `0xB02310`: a missing subspace means false, both coloured means equal colours, and
  otherwise it queues colouring and returns `!strict`. Lua has it as `_radiant.sim.topology.are_connected` /
  `are_strictly_connected`. Stock uses it in check_if_reachable, restock_director and similar, not in `find_path_to_entity` /
  AStarSearch. `simulation.use_topology_service` (A* `+0x2F1`) is read and never used.
- The change signal is `WakeFindersOnTopologyChange 0x7780C0`, called through lambda `0x180787A90`. That is a per-grid topology
  epoch (the hook already detours it for `topo_wake_fix`).
- Why it is not a safe oracle as it stands: colours lag behind mutation batches, and that lag grows in a starved job phase.
  Some subspaces are uncoloured. Solved paths do cross colours (886 "disconnected" solves here, 3,787-4,336 per 200-save
  run). Doors are nav filters, not topology. A pre-check on it would need strict mode, both ends coloured, no pending
  mutation and an epoch-age guard, and would then catch at most the 61 DISCONNECTED failures (~0.16 s per 15 min).
- An exact map of our own (regions rebuilt locally on every nav change, per mob size and filter, with ladders and one-way
  drops) would be a large native project.

### 6.3 Verdict: do not build
Expected gain on the 400 copy at 4x: **at most 0.45 s of A* per 15 min (1.1 % of A* work, ~0.03 ms/tick)**, and ~0.16 s with
the engine's own map. On the 200 save the ceiling is the 1.5-3 % measured before (section 3; roadmap section 3). The starved
budget goes to work that finishes (solved searches and their Lua, 62 %) and to searches the AI drops while they wait (20 %).
Pruning cannot add budget. Supply can: parallel A* (v7) or a job floor (a timing trade). Side finding for the AI chat:
the Lua that runs inside solve callbacks is 42 % of the A* job time here: `find_path_to_entity` on_success 10.0 s, the
path_tostring_cut copy of FindPathToReachableEntity (aifix_server.lua:1218) 3.6 s, `find_path_to_entity_type` 1.5 s. That
is AI think-chain work (set_think_output and what it starts) paid out of the job budget.
