# A* cancellation probe (`mods\stonehearth_expanded_pathprobe`, dev diagnostic) - 2026-11-18

Question (memory chat, from the MT chat's astar_log=2 run 20261118_195820, perf_astar_findings.md "Idle swings = A*
cancellation storms"): in busy 10-s windows 42 % of A* work is cancelled, mostly searches made by
`find_path_to_entity.lua:100` (and `find_path_to_reachable_entity.lua:80`). Who cancels them:
(a) `FindPathToEntity:_on_position_changed` (`:144-167`, the hearthling walked > 2 cells from the search start while not
thinking ahead -> destroy + restart), or (b) `stop_thinking` churn? And which activity is behind them?

## What it records (observes only)
Wraps `PathFinderComponent:find_path_to_entity` (`pathfinder_component.lua:127`, the entry of every single-destination
A* search), `FindPathToEntity._start_pathfinder / _on_position_changed / stop_thinking` and
`FindPathToReachableEntity.start_thinking / stop_thinking / _on_destination_destroyed`. Each search is tagged with
- caller: `fpte_now` (find_path_to_entity from where the hearthling stands), `fpte_future` (thinking ahead),
  `fpte_restart` (the restart after a position change), `fpre` (find_path_to_reachable_entity), `other` (file:line)
- destination kind: `chunk`, `stockpile`, `storage`, else the entity uri
- the hearthling's activity: last part of its AI status text key when the search starts (what it is doing NOW; for
  thinking-ahead searches that is the current job, the destination tells the next one)

and each cancel (handle destroyed before solved / exhausted) with its cause: `position`, `stop_thinking`, `dest_gone`,
`other`; "stopped" = that cancel removed the last destination of the shared A* search, so the engine search stopped.

Game log (category `stonehearth_expanded_pathprobe`):
- every 10 s: `pathprobe: win starts N (fpte now / future / restart; fpre; other) solved exhausted | cancelled: position
  N (search-seconds, stopped) stop_thinking ... dest_gone ... other ... | stop_before_start pos_events pos_restarts
  repeat5 live` (repeat5 = the same hearthling searches the same destination again within 5 s of a cancel, restarts
  apart; stop_before_start = stopped while still waiting out the start delay, no search made)
- every 60 s: `pathprobe: top <caller>|<destination>|<activity> starts solved exhausted cancelled (by cause; seconds)`
  for the 15 keys with most cancels, and `pathprobe: other callers: file:line=N`.

## Offline test
`tools\luarun\tests\pathprobe_test.lua` on the real stock `find_path_to_entity.lua`, `find_path_to_reachable_entity.lua`,
`pathfinder_component.lua`, `astar_search.lua` and radiant's `destructor.lua` with a fake engine:
- scripted scenario with known answers (position restart, stop mid-search and before the start delay, solved,
  exhausted, destination destroyed, other caller on a shared search, repeat within 5 s): all counts exact;
- 30,000 random ops x 3 seeds, worlds without / with the probe: the trace of every engine-visible call (A* create /
  source / add / remove / start / destroy, every ai:* call, timers, errors) identical, every probe path reached, 0 probe
  errors. Only difference: astar_search.lua runs the callbacks of one solve / exhaust event in pairs() order over the
  callback functions (by address: unspecified and different between any two game runs anyway); the probe's wrapper
  functions have other addresses, so that order can differ; every callback still runs.
Run: `luarun.exe <lua-5.1.5.dll> pathprobe_test.lua <extracted stonehearth.smod root> <extracted radiant.smod root>
<mods\stonehearth_expanded_pathprobe\stonehearth_expanded_pathprobe_server.lua> [ops] [seed]`.

## Result: run 20261118_204044 (pathprobe_100, 100 save, 15 min, astar_log=2, 19.39 t/s, 0 errors)
`tools\pathprobe_sum.ps1 -Run <run>`: 93 probe windows of 10 s joined with the hook timeline, thirds by server idle %.
| per 10 s | busy (idle 8.2 %) | middle (11.7 %) | quiet (26.2 %) |
|---|---|---|---|
| ticks/s | 19.22 | 19.32 | 18.85 |
| searches started (find_path_to_entity now / future / restart, reachable) | 3,065 (644 / 125 / 748, 1,547) | 2,295 | 1,342 (542 / 174 / 44, 581) |
| solved / exhausted | 1,489 / 177 | 1,634 / 135 | 1,059 / 117 |
| cancelled by **position** restart (search-seconds; engine search stopped) | **747** (273 s; 611) | 206 (76 s; 172) | 43 (14 s; 39) |
| cancelled by **stop_thinking** (search-seconds; engine search stopped) | **636** (521 s; 351) | 335 (147 s; 212) | 114 (19 s; 73) |
| grid moves seen by restart traces / restarts | 2,572 / 748 | 825 / 208 | 219 / 44 |
| hook: A* searches created / A* work / cancelled A* work | 2,109 / 4,213 ms / 1,310 ms | 1,892 / 4,142 / 429 | 1,424 / 3,131 / 124 |
The probe's stopped-search counts match the hook's cancelled searches (busy: 962 vs 944 per window).

**Verdict: both, with different shapes.** Position restarts are the storm driver: 17x more per window busy vs quiet
(stop_thinking 5.6x), and 64 % of the engine searches actually stopped in busy windows (611 of 962). stop_thinking
cancels older searches (0.82 s average age vs 0.36 s), so by search-seconds it is the larger share (521 vs 273 s).

**Who** (sums of the per-minute top-15 lists, 87,793 of 207,762 starts):
- Position restarts: hearthlings thinking in the background, from the cell they stand on, about a path to stone / ore /
  clay items (51 % of position cancels) or storage (46 %) while they walk for their current job:
  collect_building_material 42 %, fabricate_structure 25 %, mine 22 %. The restarted searches almost never finish:
  `fpte_restart -> stone / ore / clay` 9,000 starts, 204 solved (2 %), 8,431 cancelled again; each initial search
  (595) is restarted ~15 times.
- stop_thinking: mostly `find_path_to_reachable_entity` (68 %) to candidate materials (logs 22 %, stone / ore / clay
  22 %, resource_delivery 7 %) and `find_path_to_entity` to storage (25 %); activity fabricate_structure 55 %, idle
  23 %: the material item finders re-selecting / abandoning candidates upstream, which stops the path search below.
- Note for astar_log: with the probe deployed the hook attributes every search to the probe's wrapper
  (`stonehearth_expanded_pathprobe_server.lua:161`), so the hook's per-action split is lost in this run; the probe's own split
  replaces it.

**Exact fix: none found.** A restart is what gives a path from the hearthling's current cell, and stop_thinking is
the AI dropping a branch upstream; any change moves when think results arrive, which changes decisions (preemption,
which candidate wins). The waste fills spare job-phase time on this save (busy windows ran as fast as quiet ones,
19.22 vs 18.85 t/s): it costs idle CPU, not ticks, on the 100 save. Behaviour options (switch + play test) if it ever
matters, e.g. on the 200 save where there is no spare time: do not re-search from the current cell while the
hearthling is walking (start / restart once it has stood still briefly) - removes the 2 %-solved restart chains, but
makes background preemption react later; restarting only after the search has run a minimum time is the milder form.

## 200 save: run 20261118_210459 (pathprobe_200, 15 min, astar_log=2, 19.05 t/s, 0 errors)
Thirds by stopped searches per window (`-SplitBy cancel`; idle % gives the same picture):
| per 10 s | most cancelling | middle | least cancelling |
|---|---|---|---|
| **ticks/s** | **18.69** | 19.08 | **18.56** |
| server idle | 6.5 % | 7.9 % | 18.5 % |
| cancelled: position / stop_thinking (engine search stopped) | 1,194 / 785 (885 / 496) | 391 / 406 (355 / 317) | 111 / 129 (104 / 109) |
| A* work / of it cancelled (hook) | 2,608 ms / 692 ms (27 %) | 3,103 / 543 (17 %) | 2,973 / 256 (9 %) |
| solved / started | 696 / 2,784 | 499 / 1,460 | 546 / 931 |

**Does the waste cost ticks? No, not measurably.** Ticks/s does not follow the cancellation level: the least
cancelling third is no faster than the most cancelling one (18.56 vs 18.69; the middle 19.08), on this save as on the 100
save. The A* work per window is about the same in all thirds (2.6-3.1 s per 10 s): the job phase caps it, so the
cancelled work displaces useful A* work inside that cap (27 % of it wasted in the most cancelling windows, 9 % in the
least) instead of taking tick time. What a behaviour change could buy is quicker path answers for the other
hearthlings sharing that budget, not ticks; that is unmeasured. Same patterns as on the 100 save, with storage as the
main restart target: `fpte_restart -> storage` while hauling building material (10,035 starts, 441 solved), building,
restocking, mining, ladder building; stop_thinking mostly `fpre -> chunk` for idle builders (22,909 starts, 5,604
cancelled; ~3 s old on average when stopped) and material candidates.

## Run needed (done: 20261118_204044)
100 save, 15 min hands-off, the usual build plus `astar_log=2` (so the A* windows join the probe's 10-s lines by wall
clock), with `mods\stonehearth_expanded_pathprobe` copied into the dev copy for that run only and removed afterwards (logging only,
~22 log lines a minute).
