# Pathfinding (A*) load: where the server time goes (2026-11-16)

Tool: hook feature `astar_log=1` (per AStarPathFinder: creating Lua site = first Lua frame of the state that passed
the name in, name = Tasklet name std::string at pf+0x20, Work time from the job hook, solved / exhausted callbacks
0xB4D7E0 / 0xB4CAB0, start / restart 0xB4F760 / 0xB4BF60, dtor 0xB381E0) -> `astar_sites.tsv` every minute; plus
timing of the topology-change finder wake FUN_1807780c0. Run `20261116_212941` (all memory fixes, no profiler,
105-hearthling benchmark save, speed 1): 18.61 ticks/s, server 73.5 % busy, A* 12.2 ms/tick on average.

## First 5 minutes after load (the saturated phase the user sees as 100 % / dips)
| | value |
|---|---|
| A* work | 51.4 s of server time in ~306 s |
| share from `stonehearth/components/pathfinder/astar_search.lua:100` (vanilla AStarSearch, used by every find_path action) | **94.6 %** |
| pathfinders created / solved callbacks / exhausted callbacks / restarts | 19,146 / 10,787 / **20,432** / **59,140** |
| destroyed without ever solving | 9,555 |
| A* work spent on pathfinders that never solved | **20.5 s = 40 %** |
| chase_entity_action.lua:226 ("chase entity") | 2.1 % of work, 875 restarts for 179 pathfinders |
| item_path_finder (pathfinder_component.lua:234) | small |

Reading:
- AStarSearch (vanilla Lua) shares ONE engine pathfinder per (entity, start location) between many destinations; every
  add_destination / remove_destination (each AI re-think) makes the engine restart the search from scratch
  (internal remove-dst 0xB49B90 -> restart). ~3 restarts per pathfinder.
- More searches end "exhausted" (destination not reached within the cost bound / reachable area) than solved: AI
  candidates are often unreachable, and each exhausted search first floods the reachable area.
- So the waste is (a) restart churn and (b) repeated searches toward unreachable destinations.

## Topology-change finder wake (FUN_1807780c0, "ipfs / itfs being awakened due to topology change")
- 351 calls in 613 s, 19.4 s total = ~55 ms per call, max **318 ms** (a visible hitch), ~3 % of wall time.
- Allocation churn: it builds temporary unordered_maps per item(-path)finder (FUN_18076f920 copies an empty 8-bucket
  template engine+0x395FE50) -> ~127 GB allocated per half hour in tiny blocks (see engine_leaks.md, run 4 churn).
- Exact split (temp containers vs. the wake calls themselves) still unknown -> needs a CPU sampling profile
  (WPR, elevated) during building.

## Topology wake: root cause found (2026-11-16 late)
FUN_1807780c0 snapshots the item-path-finder registry (engine+0x262C9B0) and the item-finder registry
(engine+0x395FE50). Then, for EVERY finder, it copies the whole registry twice to test membership:
`FUN_18076f9c0` / `FUN_18076f920` = copy-construct from the global.
- It compares the find() result of copy #2 with end() of copy #1. The test is therefore always true: a by-value
  getter used as `GetSet().find(x) != GetSet().end()`.
- Cost: O(N^2) node allocations per call.
- Fix `topo_wake_fix=1`:
  - one snapshot per registry;
  - membership checked on the LIVE registry with the engine's own find (0x7915F0 / 0x7914C0);
  - same wake calls in the same order: ipf `vtbl(e+8)[2](e+8)` (0x77883C), itf `vtbl(e)[2](e)` (0x778955);
  - Simulation+0x1488 state handled as the original.
  It is strictly safer: a finder removed by an earlier wake is skipped instead of being called.

## Lua event dispatch copy (event_copy_fix=1)
EventManager::trigger's dispatch lambda (0x180FEEBE0) copies the event's listener table (EASTL hashtable) with
FUN_180fe7f60 before calling the listeners. The tables never shrink, so a busy event keeps a ~19k-bucket array (150 KB)
that is allocated, zeroed, walked and freed on every trigger (7.7 GB / 23 min). The replacement makes an identical node
chain in a 2-bucket array. FUN_180fe7f60's only caller is the dispatch lambda, which only iterates and then frees the copy.

## Outcome classification (2026-11-17, run 20261117_011940, astar_log=1, 736 s from start)
Every A* work segment (work since the previous outcome) is charged to how it ended (`astar_outcomes.tsv`; hooks: OnExhausted
by return address, PopClosestOpenNode for cost-bound detection, OnSolved, Restart with reason r8). Total A* work 168.8 s.

| Kind | n | Work % | avg ms | avg closed nodes |
|---|---|---|---|---|
| solved | 47,645 | 59.2 | 2.10 | 1,507 |
| cancelled (last destination removed mid-search) | 15,403 | 12.4 | 1.36 | 888 |
| destroyed mid-search (pathfinder deleted) | 36,830 | 11.6 | 0.53 | - |
| cost bound (`g+h > max_cost`) | 2,245 | 11.1 | 8.38 | 5,803 |
| restart threw the closed set away | 81,315 | 4.9 | 0.10 | 84 |
| managed, all destinations empty | 228 | 0.3 | | |
| **open set empty (exact unreachable)** | **0** | 0 | | |

- **No search ever ends with an empty open set.** Every real failure is the cost bound. Design 4b1 (keep a complete flood) has
  nothing to keep; 4a2 (failure memo) only applies to cost-bound failures: repeats of the same key within 5 s = 546 (3.9 s, 2.3 %).
- **Topology is not a safe oracle.** 176 solved searches had verdict DISCONNECTED; 362 of 47,645 solved paths (690 of 2.03 M edges)
  cross subspace colors, all within ~2 s of a topology change (colors are reassigned incrementally: 283, 705, 761, 787, ... next to
  the big component 33). A topology fast-fail (4a1) would wrongly fail reachable searches, and it could only have caught the 620
  cost-bound failures with verdict DISCONNECTED (~3 % of A* work). Dropped.
- Restart reasons: "dst inside closed bounding box changed" 3,334 restarts, 6.7 s lost (avg 1,902 closed nodes thrown away; mostly
  `chase_entity_action.lua:226`, a moving target); "pathfinder stopped" 76,534 (1.1 s); "added destination to exhausted search"
  1,447 (0.5 s). "source location changed" (76,429) and "reset requested" (35,688) never act.
- Solved repeats (same source entity + cell + destinations within 5 s): 5,987 (7.0 s, 4 % of A* work) = path-replay ceiling.
- Per hearthling `astar_search.lua:100` costs ~1.2-1.5 s per 12 min each; `chase_entity_action.lua:226` is the top single site (2.3 s).

**Conclusion:** the waste designs in `re_astar_waste.md` cap out at ~10 % combined. The bulk is the cost of the search itself.

## Native CPU profile of A* (2026-11-17, run 20261117_013559, native_prof=1, 119k samples)
Sampler thread suspends the server thread at ~1 kHz while it is inside an A* job and walks the stack (own .pdata lookup +
RtlVirtualUnwind). `tools\native_prof_names.ps1` maps RVAs to names. Inclusive shares of A* time: step 0xB500D0 86.6 %,
nav neighbor enumeration 0x64B040 63.7 %, AddOpenNode 0xB3B200 38.9 %, 0x6626E0/0x662950 ~33 %, std::function invoke 0x664380
12.6 %, 0xB45070 8.5 %, PopClosestOpenNode 7.1 %, h to closest destination 0xB442C0 6.0 %, PathFinderEntityDst::vfunc_1 3.2 %
(calls into Lua through luabind from inside the step). Hot-loop RE: `re_astar_hotloop.md`.

## Fix directions (next phase)
1. Unreachable cache: remember (source region/tile, destination) pairs that exhausted, until the topology changes;
   fail fast instead of flooding again. Engine-side (hook around start/restart + exhausted callback) or Lua-side in
   AStarSearch / find_path actions (vanilla override mod, helps everyone).
2. Incremental destination changes: adding/removing a destination should not throw away the explored closed set
   (engine RE of 0xB49B90 / restart path; bigger change).
3. Topology wake: avoid the per-finder temporary containers; only wake finders whose region intersects the changed
   area (needs the profile first).
4. Then revisit parallel A* (stable since v6, not faster yet) once the per-search waste is gone.

## Idle swings = A* cancellation storms (2026-11-18, run 20261118_195820, 100 save, 15 min, `astar_log=2`) [MEASURED]
Question (the user, watching the perf panel during jb8_100): what makes idle go up and down? Tool: `astar_log=2` (branch
astar-diag 24a8f43, worktree StonehearthPerf-mt, diagnostic only): every 10 s `astar_history.tsv` gets the window's A* work
and outcomes, total and per requesting action (first Lua frame outside `stonehearth/components/pathfinder/`), joined with
`timeline.tsv` by t_s. `pf_zombie_fix` stayed on (astar_log=1 turned it off). Run: 19.44 ticks/s, 0 CHECKs / tracebacks,
current defaults (trim 8) + the combined switches.

**Whole run:** 344 s of A* work; by how the work ended: solved 49.6 % (139k paths), **cancelled 21.2 %** (54k: the last
destination removed mid-search), destroyed mid-search 16.1 %, cost bound 9.6 %, restart 3.3 %; 157k pathfinders created.

**Busy vs quiet windows** (87 windows of 10 s, split into thirds by server idle %):
| | idle % | ticks/s | job phase ms/s | A* ms/s | Lua update ms/s | pathfinders created/s | solved/s | solved | cancelled | cost bound | destroyed | restart |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| busy | 7.4 | 19.29 | 518 | 438 | 246 | **234** | 129 | 33.6 % | **41.7 %** | 7.7 % | 13.5 % | 3.3 % |
| middle | 11.4 | 19.46 | 523 | 443 | 207 | 178 | 188 | 55.0 % | 13.5 % | 11.7 % | 16.1 % | 3.5 % |
| quiet | 28.2 | 19.57 | 332 | 278 | 158 | 116 | 150 | 65.7 % | 1.9 % | 9.2 % | 20.1 % | 3.0 % |

- **The busy stretches are cancellation storms**, not more useful pathfinding: twice as many searches start (234/s vs 116/s),
  fewer finish (129/s vs 150/s), and 42 % of the A* work is cancelled (2 % in quiet windows). The busy windows come in
  long runs (most of minutes 0-5, 9-10) and the quiet ones in clusters (t 474-515 s, 782-874 s).
- **By action** (busy third vs quiet third, ~290 s each):
| action (first Lua frame outside the pathfinder plumbing) | window | A* work | pathfinders | cancelled | solved work | cancelled work | destroyed work |
|---|---|---|---|---|---|---|---|
| `ai/actions/find_path_to_entity.lua:100` | busy | 63.4 s | 40,176 | **32,367** | 9.9 s | **44.2 s** | 7.2 s |
| | quiet | 33.2 s | 14,032 | 966 | 19.3 s | 0.9 s | 8.9 s |
| `ai/actions/find_path_to_reachable_entity.lua:80` | busy | 59.9 s | 25,046 | 7,503 | 30.1 s | 9.5 s | 9.5 s |
| | quiet | 36.0 s | 15,689 | 544 | 25.6 s | 0.6 s | 7.1 s |
| `ai/actions/find_path_to_entity_type.lua:96` | busy | 6.7 s | 3,874 | 152 | 3.4 s | 0.1 s | 0.7 s |
| | quiet | 13.3 s | 4,159 | 96 | 10.2 s | 0.1 s | 0.6 s |
- **Prime suspect (code, not yet measured per path):** vanilla `find_path_to_entity.lua` restarts its search whenever the
  hearthling has moved more than 2 cells from where the search started and the AI is not thinking ahead
  (`_on_position_changed`, lines 144-167: `_cleanup()` -> `pathfinder:destroy()` -> remove_destination = "cancelled",
  then a new search from the new cell). A walking hearthling that thinks about its next step with the current location
  starts a new A* every ~3 cells. The other cancel path is `stop_thinking` (think churn: another action wins).
  The share of each is the next measurement (a Lua-side count of the two paths per 10 s, plus the activity above the
  generic find_path actions, which is in the AI execution-frame chain, not on the Lua stack).
- On the 100 save this costs no ticks (at the cap: busy 19.29 vs quiet 19.57 ticks/s); on the 200 save the same bursts
  are what fills the job phase. Fixing it is AI behaviour (Lua), i.e. section 2 / the AI chat, not threading.

## Item path finders: restart waste (2026-11-18, run 20261118_210459 pathprobe_200, 200 save, `astar_log=2`) [MEASURED + CODE]
Asked after ai-perf `docs/ipf_cost.md` "Second pass": ~1/3 of all A* runs nested inside `ItemPathFinder::Work` `0xB5CC90`.
- **Size:** the ipf's nested A* (site `ai/actions/find_path_to_entity_type.lua:96`) did 115.5 s of A* work = **42 % of all
  A* work**, ~6.5 ms per tick. Of that, **79.2 s (69 %, ~4.5 ms/tick) was thrown away by restarts**; solved 25 %,
  cancelled 3 %, cost bound 3 %, destroyed mid-search 0.6 %.
- **Cause [CODE]:** each Work adds the item query's new candidates with `add_destination` `0xB39070`, which calls
  `OnDstChanged(pf, dst, "added destination")` `0xB477C0`. If the new destination region intersects the closed bounding
  box (`pf+0x1B8`), the search restarts with "dst inside closed bounding box changed" and `ClearNodes` drops the flood.
  That reason lost 81.0 s in this run (98 % of it ipf); 36,818 restarts, 2,437 closed nodes each, and 69 % of them came
  right after another restart. These are chains: "increasing radius for query" feeds the next candidates into the area
  already explored. Destination moves reach the same function through the trace lambdas (lines 137784 / 137810 of
  `_global_009.c`, with their own r8 reason).
- **Re-arms** ("added destination to exhausted search", 19k) lose only 1.7 s; the flood was already freed at exhaustion.
- **Exact cut?** A restart is only redundant when a fresh search would re-reach the same state. That is the case when the
  new destination changes no heuristic or goal test of any closed / open node, and nothing else changed since the seed.
  Expected to be rare inside the explored box. Keeping the flood instead (`re_astar_waste.md` 4b2) is a decision change.
- **Probe built (branch `ipf-skip-probe`, off by default): `astar_skip_probe=1` with `astar_log=2`.** Observe only.
  - At each bbox restart it keeps the old segment's pop count N, an order hash of its pops, a positional hash of its open
    heap, the cost bound and the heap flags (`skip_probe_core.h`).
  - Right before the fresh search's pop N+1 it compares them. Equal = continuing would have been identical ("would
    skip", with the lost work that skip would have saved).
  - Destination changes before the reseed join the batch. Later changes, restarts, solves, exhaustion or a destroy end
    the comparison under their own class.
  - It also counts OnDstChanged calls by r8 reason and engine state, and how many restart.
  - Output: `astar_outcomes.tsv` sections `skip_probe_trigger` / `dst_changed_reason`, plus the hook.log line
    "A* skip probe:".
  - Offline test: `native\test\skip_probe_test.cpp` runs a mini A* with the engine's node / pathfinder layout and checks
    every EQUIVALENT verdict against a real continuation. 4 seeds x 4-6k trials: 7,189 equivalent verdicts, 0 false
    skips. Equivalent verdicts occurred only for new destinations far from the flood.
  - Run (needs the game slot): `bench_run.ps1 -Name skipprobe_200 -SaveId 1794936607895 -MeasureSeconds 900
    -Set "astar_log=2,astar_skip_probe=1"`.
- **Result: skipprobe_200 (run 20261119_005207, 200 save, 15 min, `astar_log=2,astar_skip_probe=1`).** 19.11 t/s (probe
  overhead within noise vs pathprobe_200 19.05), 0 CHECKs, 0 tracebacks, 0 asserts. The ipf site did 122.2 s of A*
  work; 82.6 s of it was lost to restarts.
  - **54,348 bbox restarts, 86.6 s of lost work. EQUIVALENT (an exact skip would have been identical): 2,104 = 3.9 %,
    but only 1.2 s = 1.4 % of the lost work. The narrow exact cut is not worth building.**
  - **Trigger (r8):** 25 % "added destination" (13,487 restarts, 17.3 s lost). **75 % come from destination traces**
    (40,861 restarts, 69.2 s lost), almost all "adjacent region changed" (40,600; mob transform changed 261).
    OnDstChanged calls: adjacent region changed 1,041,065 (851k eligible), added destination 243,197 (166k while a
    restart was pending = batches), mob transform changed 135,069 (132k pending).
  - **Classes, added destination:** the fresh search solved before reaching the old pop count in 7,506 of 13,487
    restarts. The new item is usually near, and restarting reaches it sooner, so most of that "lost" work bought an
    earlier answer. Interrupted by another destination change: 4,113. Diverged: 1,784.
  - **Classes, destination traces:** interrupted by another destination change in 34,496 of 40,861 (63.4 s): restart
    chains (77 % of all bbox restarts follow another restart). "Interrupted" means the comparison never completed, not
    that the state differed. If many of those adjacent-region notifications rebuild an identical region, they are pure
    waste that this probe cannot see.
  - **Next exact candidate (not built):** a per-destination region hash. When "adjacent region changed" arrives with a
    region identical to the one the search last saw, the destination set is unchanged and the restart is provably a
    no-op. First measure: count identical-region notifications and the restarts they trigger (observe only).
- **Built (2026-11-19, same branch): `astar_skip_probe=2` = the probe + a per-destination region hash** (offline, not
  run yet). At every OnDstChanged it hashes the destination's world region, exactly as the engine is about to test it:
  dst+0xB0 / +0x98, every cube's 6 doubles + tag in order, padding not hashed. It compares with that destination's hash
  at its previous notification ("added destination" sets the baseline).
  - Classes: region IDENTICAL / changed / no baseline / unreadable, per reason, with calls, eligible calls (no restart
    pending, not exhausted, flood started), bbox restarts caused and the work they dropped.
  - Output: astar_outcomes.tsv section `dst_region_reason`; hook.log "A* dst region probe:" per minute.
  - Baselines live in a direct-mapped 4 MB table (2^18 slots). A collision loses a baseline ("no baseline"), never
    yields a false "identical".
  - Offline test additions (skip_probe_test.cpp): the hash ignores padding and sees any changed double or tag; 3 M table
    operations with 400k destinations gave 0 false "identical".
  - Caveat for any fix built on it: skipping an identical-region restart keeps all the search's information, but it is
    not exact against the engine. The engine would restart, and the fresh search can pick a different path or item than
    the continuation (skip probe: 3.9 % equivalent). So it would be a decision change: a switch, off by default, play
    test.
  - Run: `bench_run.ps1 -Name dstregion_200 -SaveId 1794936607895 -MeasureSeconds 900 -Set "astar_log=2,astar_skip_probe=2"`.
- **Result: dstregion_200 (run 20261119_021201, 200 save, 15 min, `astar_log=2,astar_skip_probe=2`).** 19.07 t/s,
  0 CHECKs / tracebacks / asserts. **The notifications are real changes, not spurious: no exact cut here either.**
  - "adjacent region changed": 503,846 calls. Region identical in only 3,851 (0.8 %), causing 245 restarts / 0.3 s of
    lost work; changed in 499,984, causing 24,519 restarts / 50.6 s.
  - "mob transform changed": identical in 97,859 of 148,520 calls, but almost all while a restart was already pending
    (eligible 1,622): 198 restarts / 0.13 s.
  - "added destination" (no baseline by definition): 14,278 restarts / 17.2 s.
  - All restarts that followed an identical-region notification: **443 of 39,339 (0.4 of 68.3 s lost)**. The skip
    probe again found 1,354 equivalent (1.0 s).
  - What is left: destination regions really change (~550 adjacent-region rebuilds per second with a different
    result). Why the items' adjacent regions churn that much (neighbouring items, standability) is a separate, Lua /
    gameplay-side question; the restarts then follow the engine's rule. Probe work on this item is done.
