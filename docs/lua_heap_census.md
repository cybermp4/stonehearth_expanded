# Lua heap growth: what the table census showed, and a census of the whole heap

Written 2026-11-28 for Beta 4 item "Lua memory growth" (coordinator: the census run `runs\20261128_043437`, the 200 save at
1x, grew the Lua heap 1,067 -> 1,197 MB in 60 min; of the part reachable from globals, the growth was in stonehearth.job
+21.6k tables and stonehearth.calendar +14.4k tables).

## 1. What the table census of 20261128_043437 says

`tools\lua_census.lua` (memory-flat branch) walks tables only: from the globals `stonehearth.*`, `stonehearth_ace.*`,
`radiant.*`, `_G.*` in that order (alphabetical within each), counting every table under the FIRST root that reaches it.
It follows table keys and values, not functions, upvalues, userdata or the registry.

| root | tables at 2 min | at 62 min | change | entries change |
|---|---|---|---|---|
| stonehearth.job | 95,347 | 116,924 | **+21,577** | +138,723 |
| stonehearth_ace.crafter_info | 23,415 | 1,692 | **-21,723** | -138,783 |
| stonehearth.calendar | 161,917 | 176,318 | +14,401 | +13,044 |
| every listed root together | 432,604 | 447,993 | +15,389 | +15,788 |

- **stonehearth.job did not grow.** Its +21,577 tables / +138,723 entries are, to within 150 tables, the -21,723 / -138,783
  of `stonehearth_ace.crafter_info`: the same ~21.7k tables (ACE's crafter data) were reached through the job service at
  62 min (walked earlier: `stonehearth.*` before `stonehearth_ace.*`) and through crafter_info at 2 min. A re-attribution
  of the walk order, not growth.
- **stonehearth.calendar: +14.4k tables, +13k entries** (under one entry per table: mostly empty or one-entry tables).
  Through the calendar's timers and alarms the walk reaches the game objects that timer bindings point at
  (`radiant.bind` = `{type, obj, fn, args}`, `args` empty when there are none), so the calendar's count is "objects reached
  through a timer first". The town changed in the hour: 99 tombstones appear in the world list, two hearthling uris
  dropped from 96 / 51 to 41 / under the list's cut-off (dozens of deaths), +125 ladders, +136 structures. Part of +14.4k is
  that; whether part is dead owners kept by timers cannot be told from this census.
- **The reachable tables grew by 15.4k in total, i.e. a few MB, against 130 MB of heap.** `collectgarbage('count')` also
  counts garbage not yet collected, but the Beta 3 soak's lowest live value per 10 min rose ~3 MB/min (~180 MB/h,
  docs\memory_flat_plan.md 1), so most of the live growth is OUTSIDE what a table walk from the globals can see:
  closures and their upvalues (module-local state lives there), objects held only from C++ or the registry (event
  listeners, non-persistent timers, trace callbacks), strings, userdata.

Code read for the two candidates (stock + ACE 0.9.6.22, no leak found):
- calendar: `CalendarService` alarms (`_past_alarms` dropped at midnight when dead, `_future_alarms` popped), radiant's
  `TimeTracker` (a destroyed timer stays in its bucket until its own expiry time, then is dropped: bounded by the
  duration), `TimerController` / `NonPersistentTimer` (destroy nils `_fn`). The hearthling observers that set
  persistent timers / alarms (health, sleepiness, nutrition, safety, personality, goto_sleep) destroy them in destroy /
  stop_thinking. ACE has no calendar or job service of its own.
- job: `JobService` / `PlayerJobsController` / `JobInfoController` hold per-player, per-job data (members by entity id,
  removed on demote), order lists, recipe lists rebuilt at load.

## 2. The whole-heap census (this branch)

- `radiant_heapcensus` (native\lua51\src\lradiant_census.c, an extra export of our source-built lua dll): walks every
  collectable object of the server's global_State (`g->rootgc`, with the userdata after the main thread, and the string
  table) and groups:
  - tables with a metatable by the metatable, named from `package.loaded` / the globals two levels deep (a radiant class
    instance's metatable is its class, the module's return value);
    In the game these names mostly did not resolve (radiant's require keeps its own module cache, not package.loaded):
    such metatables show as `mt?{...}` with their smallest keys, method names, which identify the class well enough.
  - tables without one by key shape (up to 4 of the smallest string keys; `#` = also an array part / other keys);
  - Lua closures by definition site (Proto `source:linedefined`), with their upvalue count;
  - C closures by function (module+RVA), userdata by metatable name + luabind holder type (RTTI);
  - totals for tables, closures, userdata, protos, upvalues, threads, strings.
  - a second view, `reg_*`: the values the Lua registry holds DIRECTLY (luaL_ref from C++: event listeners, engine
    callbacks, traces), grouped the same way. What only C++ keeps alive shows there; a cycle through a registry ref
    (e.g. a callback whose upvalue reaches the C++ object that holds the ref) is invisible to the collector.
  - Context (MT A* chat, branch path-vector-leak 34f192f, docs\path_vector_leak.md): our PATCH 53 (path_points_reuse)
    keeps `points_mover = self._mover` in the pursuing_changed_cb upvalue; FollowPath holds that callback in the registry
    until its destructor, so every follow-path mover leaks with its Path, vectors, Lua points table and the captured
    action / ai / entity. It should show as a growing `lua_closure` / `reg_lua_closure` site in our ACE mod and the
    captured classes / shapes; the run keeps PATCH 53 as shipped (on), the weak-mover fix is measured after it.
- Read-only: nothing in Lua is written or allocated, no Lua code runs, so no GC step can happen during the walk; objects
  found dead during a sweep are skipped and not followed. Incremental collector only.
- Hook switch `lua_heap_census=N` (features.ini, 0 = off; diagnostic): the hook calls it on the server thread before the
  idle GC loop (call site 0x76BF7F, no Lua running), every N minutes and whenever the run folder has a file
  `heap_census_now` (`tools\heap_census_trigger.ps1 -Minutes "2,62"` writes it at bench_run window minutes). Output
  `lua_heap_census.tsv` + a hook.log line per census. Stalls the server for the walk (estimate ~1 s for a few million
  objects).
- `tools\heap_census_diff.ps1 -Run <run folder>`: totals and the largest growth per section between two censuses, per hour.
- Offline test `native\test\heap_census_test.cpp` (build_heap_census_test.cmd): known objects (3000 class instances, 2000
  shaped tables, 1500 closures from one site, userdata, strings) grouped as expected, and a census after every step of
  a whole incremental GC cycle (sweep states included) with counts always between the live and the earlier number.

## 3. The run that answers it

The census run's settings (200 save at 1x, shipped defaults, 60+ min window) plus `lua_heap_census=1440` (no timer) and
the trigger at window minutes 2 and 62 (and 32 for the shape of the curve). Then heap_census_diff: the closures, tables
and userdata that grow, by definition site / class / shape. A real leak shows as a site or class growing steadily
without a matching growth of the town; the fix then goes in stonehearth_expanded_bugfix (stock) or
stonehearth_expanded_ace (ACE), exact where possible, behind a switch.

## 4. Result: run 20261128_073657 (2026-11-28 07:36-08:42; out runs\lua_heap_census_0736)

200 save, 1x, shipped defaults (132 features.player.ini keys, Lua fixes at their defaults: PATCH 53 on) +
`lua_heap_census=1440`, 64-min window, censuses at window minutes 2 / 32 / 62 (walks 1.2-1.6 s each). Hook B4CE9A16 and
Lua dll 51F6217E built from this branch (base 92394b1); the dev copy's own Lua dll (4D5BEEC9) put back and checked. 19.18
t/s, frames > 66 ms 2.8 %, Lua updates >= 100 ms 297, 0 asserts. Offline census test ALL PASS before the run.

| per hour (census 1 -> 3) | count | MB |
|---|---|---|
| tables | +261k | +76.9 |
| userdata | +598k | +59.4 |
| Lua closures | +434k | +27.4 |
| upvalues | +704k | +26.8 |
| strings / threads / protos | +14k / +243 / +178 | +1.2 / +0.5 / +0.1 |
| total | | ~ +192 MB (~3.2 MB/min, the soak's Lua growth) |

The censuses run in the GC's propagate state, so the counts include garbage not yet collected (userdata in particular
swing between censuses); sites that grow steadily in both halves are what stays.

1. **PATCH 53 (path_points_reuse, ours, stonehearth_expanded_ace) - by far the largest.** The five closures of its
   FollowPath run (stonehearth_expanded_ace_server.lua:5128 arrived, :5136 aborted, :5141 unstick, :5146 ladder normal,
   :5171 pursuing_changed_cb) 4.7k -> 48.4k -> 90.2k each, all registry-held (`reg_lua_closure` the same numbers),
   with `FollowPath` userdata 5.4k -> 91.0k: ~85k leaked movers per hour, steady in both halves. They pin their upvalues
   (+704k), the action / ai / entity wrappers (AIContext +79k, weak_ptr<Entity> +107k) and the path points (Point3
   userdata, `{}#` array tables). The MT A* chat's diagnosis (branch path-vector-leak 34f192f: the cached
   `points_mover = self._mover` upvalue closes a cycle through the registry); its F1 fix (weak mover) is measured next.
2. **chase_repath (ours, stonehearth_expanded_bugfix) - fixed here.** Its background A*'s two callbacks
   (bugfix_server.lua:1540 / :1546) captured the path finder itself; the engine keeps them in the registry until the path
   finder's destructor, so every re-plan's path finder, callbacks and chase stayed (1,490 -> 2,329, ~1.7k/h; AStarPathFinder
   userdata +2k/h). Now the callbacks hold the chase and a search number only (stock's pattern); chase_repath_test I.
3. **Stock TargetTable - fixed here (target_table_untrace, exact, on by default).** destroy / clear kept every target's
   pre_destroy listener (target_table.lua:129, registry): 379 -> 2,110 -> 8,190, `{entity,value}` entries up to 8.2k.
4. **Stock avoid_threatening_entities_observer.lua:248 - found, NOT fixed (needs a decision).** `_observe_threat` saves the
   location trace twice (`save_trace('menace', location_trace)`), so the menace listener is never destroyed: one more
   per sighting of a threat, 4.0k -> 6.6k between censuses 2 and 3. Destroying it also stops what the leaked listeners
   still do today: a menace change of a threat that left sight can make the citizen avoid it (once per past sighting).
   That is a (small) AI decision change, so it waits for the user.
5. **ACE wilderness_signal_component.lua:166 - growth by design, not fixed.** Every wilderness signal listens to every
   entity added to the world (not only those in its region) until that entity leaves the world: 2.7k -> 6.0k -> 11.5k with
   the town's construction. A candidate for an ACE-side change (listen only inside the region), after reading
   wilderness_util.
6. Watched, no leak shown: aggro observer sensor traces (aggro_observer.lua:130, `{battery_trace,player_id_trace}`) 11.8k
   -> 7.0k -> 23.7k, up and down with fights; task_group_action.lua:86 4.9k -> 6.7k -> 8.2k (AI frames).

## Status

- Census code built and tested (offline test ALL PASS; in game: 3 censuses, 1.2-1.6 s stalls, no errors).
- Fixes 2 and 3 offline-tested (chase_repath_test A-I, target_table_untrace_test A-D, both Lua dlls); not yet run in game.
