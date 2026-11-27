# Scaling study: does Stonehearth have a hearthling cap? (2026-11-22, branch scaling-study)

The user's question (2026-11-22): "I really just think Stonehearth has a cap on hearthlings because of the way the engine
is, it can never keep up... worth trying as a test", and "what about increasing server memory". This study measures how
each server system grows from 100 to 400 hearthlings, which ones grow faster than the town, and where 1x speed falls
below the 20 ticks/s cap. Section 4 compares with how other colony sims keep big colonies running.

## 0. Short answer

- **There is a practical cap, but it is the frame budget, not a hard engine limit.** With every fix on:
  - 1x holds full speed (~19-19.5 t/s) up to ~300 hearthlings and runs at 0.89x real time with 405.
  - 4x goes from 3.5x real time at 105 to 2.78x at 405.
  - The base game is already below the 1x cap at ~100 hearthlings (0.77x) and at 0.64x with 200 (3a).
- **No single system grows like n^2.** The tick (Lua update), physics and traces grow with the town (k 0.5-1.0). The
  deadline-bound job phase (pathfinding, item search) gets what the frame has left. At 4x with 405, 47 % of ticks get
  no job time and A* work per tick falls 8x, so hearthlings wait for paths (2b, 2c).
- **Stutter grows faster than the town.** The Lua GC atomic() pause grows with the heap (44 -> 100 ms average), and
  Lua updates >= 100 ms grow at k 1.6.
- **Two Lua spots grew faster than the town:**
  - stock pet_lib.get_friends_nearby, fixed since (aifix pet_friend_scan);
  - our trapped_ladder flood, passed to the building chat.
- **More server memory barely helps (S4, 3b).**
  - Within +2 GB, no GC lever beat base on the 405 town (14.25 t/s vs 13.50-13.99). Fewer GC cycles on a bigger heap
    make each pause longer.
  - Only pause 300 + idle pause + astar_shrink=0 was faster: 14.89 t/s, +4.5 %. It cost +4.5 GB and brought GC freezes
    of up to 569 ms.
  - Stepmul and the idle pause stay stock in Normal.
- **What could raise the cap is more supply for the job phase**, chiefly path searches off the main thread (4.1). See
  section 4 for which ideas are exact.

## 1. Method

Towns (all copies; the user's own saves are never loaded or written):
| town | save id | citizens | placed beds | food items | how it was made |
|---|---|---|---|---|---|
| 100 | 1794936544755 | 105 | | | the 100 benchmark save, as it is |
| 200 | 1794936607895 | 205 | 39 | 429 | the 200 benchmark save, as it is (177 workers, 28 with another job: 9 crafters, 12 soldiers, ...) |
| 300 | 1794999000300 | 305 | 58 | 630 | copy of the 200 save + 100 citizens (tools\scaling_make_saves.ps1, run 20261122_091659) |
| 400 | 1794999000400 | 405 | 77 | 795 | the 300 copy + 100 more (same run) |

How the 300 / 400 copies were grown (tools\scaling_spawn.lua through debugtools exec_script_server, game paused):
- each new citizen goes through the game's own immigration path (stonehearth daily_report_script Immigration:_create_citizen:
  `pop:create_new_citizen()`, `promote_to(default base job)`), then copies a randomly drawn ORIGINAL citizen: promote_to
  its job (when the new citizen may take it) and level_up to its level. Worker share 86 % (205) -> 85 % (305, 405);
- they stand on free spots 8-22 blocks from the banner (radiant's find_placement_point at the banner's height);
- beds (as placed furniture) and food are added pro rata from the town's own placed beds and food stock (same uris, by
  count): the placed-bed ratio stays 19 %;
- then 3 min at 4x (beds claimed, food stored), pause, save.
- NOT added: houses, workshops, stockpiles, farms. New crafters share the existing workbenches; the new beds stand in
  the open. This is a fast-grown town, not a town built for 400. A first try (S1, 09:06) put the beds down in their
  iconic (packed) form - radiant's place_entity_at_exact_location default - and was remade (S1b, fix 90fec74).

Runs (tools\bench_run.ps1: 15-min window after a 30 s settle; main ddb7e40 for every S2 run):
- ours: `-Playtest` = main with every fix on (main's features.ini defaults + the play-test switches, Lua fixes included;
  plain bench_run leaves the newer features.ini defaults at 0, see bench_run -Playtest), on the SEGMENT-HEAP exe, because
  players get it by default (launcher Auto, distribution plan D5);
- base game: `-Vanilla` (original Lua dll and smods, every fix off, the hook only measures), on the stock exe;
- 1x and 4x for every town. 4x = each tick covers 4 x 50 ms of game time, so real speed = ticks/s / 20 x 4 (pt4x_200:
  16.2 t/s = 3.2x); at 1x real speed = ticks/s / 20. The job phase (A*, item finders) is deadline-bound: it gets what
  the frame has left after the tick (Lua update), physics and traces.

Tables: tools\scaling_report.ps1 (raw tables: scaling_s2_1x.md, scaling_s2_4x.md next to this file). Per run: bench.txt
window rows, RAM at the end (mem_timeline.tsv), server Lua GC atomic() (hook.log), job rates per tick from summary.txt
minus summary_at_start.txt, and Lua cost by system: lua_stacks_all.tsv minus its window-start copy (window only), each
sample's leaf self time credited to the first Lua file on its stack (generic radiant helpers to their caller), the file
classified by path. Growth exponent k: least squares of log(cost) on log(citizens) over the four towns; k ~ 1 grows
with the town, k ~ 2 with pairs of hearthlings (n^2).

## 2. Results: our build, every fix on (S2, runs 20261122_092839 .. 112435)

### 2a. Speed
| citizens | 1x t/s | 1x real speed | 4x t/s | 4x real speed | 1x busy ms/tick | 4x busy ms/tick |
|---|---|---|---|---|---|---|
| 105 | 19.51 | 0.98x | 17.51 | 3.50x | 40.9 | 47.7 |
| 205 | 19.14 | 0.96x | 16.18 | 3.24x | 46.3 | 56.3 |
| 305 | 18.95 | 0.95x | 15.54 | 3.11x | 47.9 | 58.3 |
| 405 | 17.86 | 0.89x | 13.89 | 2.78x | 51.1 | 64.4 |

1x holds the cap (~19-19.5 t/s is the cap in these runs) up to ~300 and is 8 % below it at 405.

### 2b. Where the time goes (ms per tick, 15-min window)
| row | 1x 105 | 1x 405 | k (1x) | 4x 105 | 4x 405 | k (4x) |
|---|---|---|---|---|---|---|
| Lua update (the tick) | 9.80 | 19.21 | 0.47 | 18.04 | 39.54 | 0.56 |
| physics (incl. the native sight sensors) | 1.35 | 5.40 | 1.02 | 2.03 | 7.67 | 0.93 |
| Lua traces | 2.90 | 5.66 | 0.45 | 4.02 | 5.54 | 0.18 |
| jobs phase total | 21.93 | 18.05 | -0.12 | 18.46 | 6.86 | -0.65 |
| - A* (direct) | 18.58 | 9.85 | -0.41 | 13.19 | 2.56 | -1.10 |
| - ItemFinder | 1.79 | 5.69 | 0.83 | 2.40 | 2.63 | 0.16 |
| idle GC | 3.84 | 0.76 | -1.18 | 3.54 | 2.51 | -0.25 |
| server RAM (private, end) | 6.9 GB | 9.5 GB | 0.24 | 7.2 GB | 9.3 GB | 0.19 |
| server Lua heap (end) | 1.35 GB | 1.85 GB | 0.25 | 1.16 GB | 2.00 GB | 0.40 |

Job throughput (window rates, summary deltas):
| citizens | 1x: ticks with < 0.5 ms of jobs | 1x: A* work calls / tick | 4x: starved ticks | 4x: A* calls / tick | 4x: item-path searches / tick |
|---|---|---|---|---|---|
| 105 | 3.6 % | 509 | 3.4 % | 354 | 306 |
| 205 | 5.5 % | 506 | 14.3 % | 273 | 178 |
| 305 | 6.7 % | 431 | 21.2 % | 154 | 110 |
| 405 | 12.0 % | 357 | 47.2 % | 44 | 29 |

Stutter (counts in the window):
| citizens | 1x frames > 66 ms | 1x Lua updates >= 100 ms | 4x frames > 66 ms | 4x Lua updates >= 100 ms | GC atomic() avg (1x / 4x) |
|---|---|---|---|---|---|
| 105 | 1.4 % | 24 | 6.5 % | 43 | 44 / 59 ms |
| 205 | 2.7 % | 111 | 15.6 % | 167 | 75 / 82 ms |
| 305 | 3.6 % | 120 | 22.2 % | 215 | 89 / 92 ms |
| 405 | 10.5 % | 275 | 42.0 % | 435 | 100 / 104 ms |

### 2c. What grows faster than the town
- No server system's per-tick cost grows like n^2 on its own. Lua by system: k 0.5-0.9 (AI framework, items / hauling,
  timers, effects, needs); physics with the native sight sensors k ~1.0 (4x: 305 -> 405 rises 1.68x, the steepest step).
- What breaks is the frame budget. The tick (Lua update), physics and traces grow with the town; the job phase gets
  what is left. At 4x the share of ticks that get (almost) no job time goes 3 % -> 47 % and A* work per tick 354 -> 44
  calls (8x less work for 4x the hearthlings, ~30x less per hearthling). At 1x the same squeeze is milder (A* 509 -> 357
  calls). Hearthlings then wait for paths - which also hides part of the Lua growth (waiting hearthlings do less).
- Stutter grows faster than the town: Lua updates >= 100 ms k 1.6-1.7, frames > 66 ms k 1.3. The GC atomic() pause
  grows with the heap (44 -> 100 ms at 1x), and every atomic() is a > 2-frame stall.
- Two Lua spots grow faster than the town (window ms per tick, 105 / 205 / 305 / 405):
  - stock `pet_lib.get_friends_nearby` (pets' idle "check out random friend"): it walks every citizen of every friendly
    player per pet think: 4x 0.27 / 0.69 / 1.29 / 2.50 (k 1.6), 1x 0.07 / 0.18 / 0.38 / 0.74 (k 1.75); n^2-shaped
    (pets x citizens, and re-thinks rise with a busier town). The copies added no pets.
  - OUR stonehearth_expanded_buildfix `trapped_ladder`: every 10 s it flood-fills (<= 12 spots, entity query + standable checks per
    spot) every citizen that has stood still for two checks, again every check: 4x 0.16 / 0.47 / 1.02 / 1.81 (k 1.77),
    1x 0.04 / 0.06 / 0.16 / 0.36. It grows because starved A* leaves more hearthlings standing - the budget squeeze
    feeds it. Exact fix possible (keep the flood result per spot until that spot's surroundings change).
  - restock_director (ACE) ~ k 1.0, with a jump at 405 (0.81 -> 2.24 at 4x).
- Combat rows rise at 405 (move_to_targetable_location 0.07 -> 0.76 ms/t at 4x): an event in that run, not growth.
- scale_200_4x logged 3 script errors + 17 AI CHECK failures: a hearthling talking to the ACE merchant
  `stonehearth_ace:npc:merchants:thoto` (no talk animation, conversation_manager.lua:320) -> the conversation frame
  re-thinks from "finished" (execution_frame.cpp:879). Content, not load.

## 3. Base game, and memory for speed (S4)

### 3a. Base game (existing runs; the full base-game column comes with the beta candidate)
The 300 / 400 base-game runs (S3) were dropped today by the user's decision: the full base column is measured on the
final beta candidate. Existing base-game runs on the same benchmark saves (`-Vanilla`, stock exe; the base game does not
change with our commits):
| town, speed | base game | ours (S2) |
|---|---|---|
| 105, 1x | 15.31 t/s = 0.77x real time, frames > 66 ms 20.5 %, Lua updates >= 100 ms 217 (20261117_093108) | 19.51 t/s, 1.4 %, 24 |
| 205, 1x | 12.71 t/s = 0.64x, 16.1 %, 202 (20261117_100809) | 19.14 t/s, 2.7 %, 111 |
| 205, 4x | 12.5 t/s = 2.5x, frames > 66 ms 20.9 % (20261120_091124, 40-min window) | 16.18 t/s = 3.24x, 15.6 % |

So the base game is under the 1x cap already at ~100 hearthlings (0.77x real time) and at 0.64x with 200. With every fix
on, 1x holds the cap to ~300 and is at 0.89x with 405.

### 3b. Memory for speed (S4, runs 20261122_153501 .. 171445; stopped after 7 of 14 runs by the user's decision)

The question: does giving the server more RAM buy speed or fewer hitches? Levers that trade memory for less GC work:
- `lua_gc_stepmul` (engine value 400): how much collection work each GC step does. Lower = slower collection and a
  bigger heap.
- `gc_idle_pause=1` (new, 0997347, off by default): the engine's idle GC loop runs only while a Lua GC cycle is due.
  Together with `lua_gc_pause` (engine 125), the heap may grow to pause % of the live heap before the next cycle starts.
- `astar_shrink=0`: A* keeps its scratch buffers instead of shrinking them above 1024 entries.

Setup:
- The 405 town at 4x, `-Playtest` (every fix on), main d21f2fe.
- Every run on the segment-heap exe, checked per run (bench.txt exe = segment, and mem_heaps.tsv shows 1 heap on a round
  address).
- `wsr_memo=0`, `rm_cache=0` in every run.
- One plain "on" run per lever, against the base run.
- Raw table: scaling_s4_405_4x.md (tools\lever_report.ps1; also busy ms/t, A* ms/t, private / Lua heap at the end).
- s4_stepmul200: the user had the in-game perf panel open for ~13 of its 15 window minutes. Its server numbers fit the
  stepmul trend (Lua update 37.1 vs 36.7 / 37.0 ms/t), so it was not repeated.

| run (405 town, 4x) | t/s | vs base | Lua upd ms/t | jobs ms/t | idle GC ms/t | frames > 66 ms | Lua upd >= 100 ms | GC atomic() n / avg / max / >= 100 ms | idle loop skipped | private peak GB | Lua heap peak GB | + GB peak |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| base (153501) | 14.25 | | 36.7 | 8.4 | 2.55 | 39.5 % | 304 | 110 / 106 / 143 / 86 | - | 9.25 | 1.91 | |
| stepmul 300 (155139) | 13.68 | -0.57 | 37.0 | 8.8 | 2.83 | 37.4 % | 335 | 102 / 107 / 148 / 80 | - | 9.39 | 1.99 | +0.14 |
| stepmul 200, panel open (160814) | 13.83 | -0.42 | 37.1 | 7.6 | 3.49 | 40.8 % | 271 | 87 / 118 / 160 / 70 | - | 9.55 | 2.06 | +0.30 |
| idle pause, pause 125 (162455) | 13.50 | -0.75 | 37.1 | 7.8 | 4.54 | 41.7 % | 257 | 98 / 105 / 168 / 42 | 34 % | 9.41 | 2.02 | +0.15 |
| idle pause, pause 150 (164135) | 13.91 | -0.34 | 32.2 | 9.6 | 4.42 | 31.9 % | 176 | 63 / 135 / 273 / 48 | 58 % | 10.16 | 2.34 | +0.90 |
| idle pause, pause 200 (165814) | 13.99 | -0.26 | 35.2 | 9.1 | 3.40 | 36.3 % | 356 | 40 / 178 / 326 / 36 | 67 % | 11.20 | 2.95 | +1.94 |
| idle pause, pause 300 + astar_shrink=0 (171445) | **14.89** | **+0.64** | 30.0 | 10.6 | 2.61 | 31.6 % | 118 | 23 / 257 / 569 / 20 | 75 % | 13.73 | 4.01 | +4.47 |

The RAM columns are in GiB, from mem_timeline.tsv over the whole run. The base run's private bytes creep 8.8 -> 9.5 GB over the window. With
pause 300, the Lua heap swings ~1.8 <-> ~4.1 GB in every 3-min segment and private bytes creep 12.2 -> 14.1 GB.
Run 7's atomic() histogram: 10 at 250-500 ms and 2 over 500 ms in 15 min, so a quarter-second-or-longer world freeze
about every 75 s. Base had none over 250 ms. Run 7 logged 0 script errors and 0 AI CHECK failures.

What it shows:
- **Up to +2 GB, no lever beats base.** Base ran 14.25 t/s; runs 2-6 ran 13.50-13.99. No base repeat was run, so
  run-to-run noise is not measured here. The point is that none of them came out above base, including the +0.9 /
  +1.9 GB ones.
- **Fewer GC cycles means longer GC pauses.** Every lever cuts the number of atomic() pauses (110 -> 98 .. 23). But
  atomic() walks the whole heap in one go, so a bigger heap makes each pause longer: the average goes 106 -> up to
  257 ms, the longest 143 -> up to 569 ms (4x).
- **The second GB buys nothing.** Idle pause 200 (+1.9 GB peak): -0.26 t/s, more Lua updates >= 100 ms (356), longest
  pause 326 ms. Idle pause 150 (+0.9 GB) had fewer hitches (frames > 66 ms 31.9 %, Lua updates >= 100 ms 176), but its
  longest pause nearly doubled (273 ms) and it was not faster.
- **Only pause 300 + astar_shrink=0 is faster, and it costs +4.5 GB.**
  - Gains: +0.64 t/s (+4.5 %, 2.98x vs 2.85x real time). Lua update 36.7 -> 30.0 ms/t: the allocation-driven GC steps
    inside the tick mostly stop. The job phase gets +2.2 ms/t. Lua updates >= 100 ms 304 -> 118, frames > 66 ms
    39.5 -> 31.6 %.
  - Costs: 13.7 GiB private (+4.5 GB, still creeping at the end) and rare but long freezes (longest 569 ms).
  - That is +0.14 t/s per GB.
  - Its share from `astar_shrink=0` is unknown: the astar_shrink-alone runs were skipped.
- **Why the smaller steps do nothing.** The 405 town at 4x is not GC-bound below that point. The idle GC loop costs
  2.5 ms of a 64 ms tick, and the cap is the starved job phase (2b). Only when the heap may grow to ~3x does GC work
  inside the tick drop enough to feed the job phase.

Verdict:
- **No lever pays within +2 GB on the 405 town. Stepmul stays stock, and the idle pause stays off in Normal.** That is
  `lua_gc_stepmul` and `lua_gc_pause` unset (engine 400 / 125) and `gc_idle_pause=0`.
- **The only candidate for "Memory use: More for speed" is run 7's set:** `gc_idle_pause=1,lua_gc_pause=300,astar_shrink=0`
  (read at start, so it needs a restart).
  - It buys +4.5 % speed and fewer medium hitches for +4.5 GB RAM and a quarter-to-half-second freeze about every 75 s.
  - Whether that is wanted is the user's call. Under the memory-first rule it is a poor trade.
  - Before it could ship as an option it would still need: an astar_shrink-alone run (to split the gain), a 100-town
    check, and a longer run to see where private bytes level off.
- Otherwise, leave the option out of the beta, or let it change nothing.

Not measured, because the batch was stopped:
- `astar_shrink=0` on its own (runs prof1024 / prof0). It only ran together with pause 300 (run 7).
- Idle pause 400 + astar_shrink=0.
- The 100 town at 4x and 1x (base + "More").

Follow-ups:
- memory_levers.md levers 1-2 (entity-region memo, resource-manager cache) need RE first. rm_cache has since been
  measured by the res-cache work: exact, no gain (docs\resource_cache.md section 5).

## 4. How other colony sims keep large colonies running (only what fits what grows here)

From the games' public developer material and well-known modding knowledge, in our words. EXACT = same game results
(the user's rule: no gameplay trade-offs); NOT EXACT = changes what or when things happen.

What grows fastest here, and the ideas that fit:

1. The job phase is starved: pathfinding and item searches get what the frame has left. This is the cap.
   - Dwarf Fortress (connectivity map) and RimWorld (regions, rooms and a reachability cache):
     - How: an impossible path is answered from a cheap pre-check (a component id per tile, or the region graph), so
       a long failing A* never starts.
     - Exactness: EXACT, if the pre-check only prunes searches that fail.
     - Here: Stonehearth has a topology service, but the share of A* work that ends in failure at 400 citizens is not
       measured. `astar_waste_probe` (docs\wasted_searches.md) counts cost-bound failures, so one probe run on the 400
       copy would size this. Cancelled work is 15-21 % of A* on the 200 save, and exact reuse is worth <= 3 %.
   - Oxygen Not Included (path probes on worker threads) and Factorio (path requests under a per-tick budget):
     - How: path searches run off the main simulation thread.
     - Exactness: EXACT if a result lands at the same tick and the same point as it does today.
     - Here: this is the one idea that adds supply to the starved phase instead of trimming demand. Our parallel A*
       v7 (`astar_parallel=2`, `astar_cores`) is built but has not been run in game.
   - A job floor (like gc_floor_ms for the GC):
     - How: give the job phase at least N ms per frame at 4x.
     - Exactness: same logic; a timing trade (fewer ticks/s, more paths per tick). NOT EXACT in timing, no rule change.
2. Work that re-checks unchanged state every few seconds, growing with how many hearthlings stand still or idle. Our
   trapped_ladder flood (k 1.7) and pet think loops are examples.
   - Factorio (sleeping entities):
     - How: idle entities sleep and are woken only by the event that can change their answer.
     - Exactness: EXACT when every wake condition is caught. Our sensor_nochange / sensor_incr / topo_wake_fix already
       follow this pattern.
     - Here: for trapped_ladder, keep the flood result per spot until a block at that spot changes. Passed to the
       building chat.
3. Per-entity scans of the whole population (pet_lib.get_friends_nearby, k 1.6-1.9).
   - RimWorld (listers and region-local searches):
     - How: listers such as ListerThings, plus "closest thing" searches that walk regions outward instead of every
       thing on the map.
     - Exactness: EXACT if the candidate set and its ORDER are the same. Here the order feeds a weighted random pick,
       so the fix must keep the citizens' iteration order (e.g. a per-tick list of citizen locations, filtered in the
       same order). Passed to the AI chat.
4. Spikes from the Lua GC (atomic() 44 -> 100 ms, Lua updates >= 100 ms k 1.6).
   - Factorio (C++, no GC) and Oxygen Not Included (the heavy grid simulation in a native DLL) keep collected heaps out
     of the main loop. RimWorld's .NET GC shows similar spikes in very large colonies.
   - What we can do without a rewrite is pacing: fewer cycles for more heap (gc_idle_pause + lua_gc_pause). S4 (3b)
     measured it: fewer cycles, but each atomic() works on a bigger heap and gets longer. No setting within +2 GB was
     faster. Pause 300 (+4.5 GB) was 4.5 % faster, with freezes up to 569 ms. Pacing trades RAM and the size of the
     longest stall for speed; it does not remove the stalls. A generational GC was tried and archived
     (branch archive/gen-gc).
5. NOT EXACT ideas, listed so they are not chased (the user's rule):
   - RimWorld rare ticks and Oxygen Not Included update buckets: run some components every N ticks or spread them over
     frames. This would cut the Lua update directly, but it changes when things happen.
   - Population caps: Dwarf Fortress players' standard FPS remedy. Our nearest limits: speed_cap (game speed by town
     size, on by default since 2026-11-22) and builder_cap.
   - Cleaning up item counts: Dwarf Fortress "atom smashing". It deletes save content (the AOC rule: never automatic).
