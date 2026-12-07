# 1.1 item 26, round 2: exact wins inside the server Lua update (2026-12-04)

Branch `lua-update-26` (worktree C:\Dev\StonehearthPerf-luaupd, from main bd379ac). Goal: the next EXACT cuts inside
the server's Lua update on the big town (405 save at 4x: Lua update 37.4-38.0 ms of ~65 ms per tick after RS1), each
behind its own switch, with a verify mode, offline tests and mutants.

## 1. Where the Lua update goes on the 405 town (ms per tick at 4x)

No run has a per-function split of the CURRENT main on the 405 save (the newest 405 runs, 20261204_190559 and
20261204_175736, are timing runs without the sampler). The ranking below joins what exists; each row says its source.

| # | cost centre | ms/t | source | exact lever |
|---|---|---|---|---|
| 1 | Lua GC steps inside the update (allocation-driven) | **10.45** (sweep 4.9, propagate 3.2, finalize 1.9) | 190559 summary (gc_step_alloc_*; 11.6k userdata freed per tick) | every Lua object not made; this round's fixes make ~1-2k fewer per tick |
| 2 | AI think / action planning (TaskAction churn, compound-action placeholders, Lua action methods) | ~4-5 Lua (+ engine) | 151903 native_prof (Lua action dispatcher 0x10CB860 self 7.3 %, 1 % ~ 0.71 ms/t); 11-23 sampler | none found that is exact and new; task_listen_index is built (opt-in), never sized on the 405 save |
| 3 | effects / animation tracks (effect_tracks __init, run_effect) | ~2.5 | 11-23 405 sampler; 12-03 ln_probe (effect_tracks __init 43.5 us x 19/t on the 200 save) | load_animation memo needs a full copy of __init (~0.05-0.1): not worth it |
| 4 | **pet "check out random friend" scan** (pet_lib.get_friends_nearby, memo on) | ~2.1 | 11-23 405 sampler (scan 1.15 + suspended 0.94) | **built: mob_reuse (pet part) + pet_dist_sq** |
| 5 | **entity location helpers** (radiant.entities get_world_location / grid / exists_in_world, ~270 calls/t on the 200 save) | ~1.7 (entities.lua) | 11-23 sampler; 12-03 ln_probe (2.9-3.2 us per call) | **built: mob_reuse** |
| 6 | item search (ItemSearch / item_finder / find_reachable_entity_type) | ~1.6 | 11-23 sampler, 12-03 ln_probe | duplicate can_acquire_ai_lease ~0.035: not worth it |
| 7 | ACE restock director (after RS1) | ~1.2 | 3.25 before RS1, full re-scans -79 % (143601) | RS2 left alone (user) |
| 8 | happiness | ~1.2 | 11-23 sampler | none exact found |
| 9 | combat (move_to_targetable, ACE location_in_range) | ~1.0 while fighting | 11-23 sampler | not looked at (fight-dependent) |
| 10 | terrain visible region (_calculate_entity_visible_region) | ~0.66 | 11-23 sampler (0.34 own + location helpers) | region dedup has representation risk; its file-local copy of get_world_grid_location keeps stock's |
| - | timers loop (after tracker_loop) | ~0.5 | timer_split_item26.md | done (tracker_loop) |
| - | logging (log.lua, create_logger in TaskAction:__init) | ~0.4 / 0.12 | 11-23 sampler | logger closure sharing ~0.05: not worth it |
| - | **ACE mining: loot pretty-printed for log lines that are not written** (radiant.util.table_tostring) | 0.05-0.06 here; **0.31-0.45 on the 200 save** | sampler runs 11-22 / 11-23 (405), 20261203_215629, 20261127_135808, 20261128_152552 (200) | **built: mining_tostring_cut (section 7)** |

Reading: after the GC, no single row is bigger than ~5 ms/t, and most rows are engine work behind luabind calls (the
lua_native_ports verdict: an exact Lua -> C port of such code does not pay). What pays is making fewer luabind objects
and calls for the same answer. Two places do that in bulk for answers that cannot differ: the mob component object
that every location question makes, and the difference Point3 the pet scan makes per citizen.

Rejected this round (too small, < 0.1 ms/t, or not exact): logger closure sharing (~0.05); events.listen method
caching (event_manager is an upvalue, unreachable without debug.getupvalue); item_finder key memo; the duplicate
can_acquire_ai_lease in ItemSearch (0.035); load_animation memo; terrain region dedup; Entity wrapper reuse (changes
userdata identity: rawequal / table keys - not exact); caching Lua components per entity (components can be removed).

## 2. Built: `mob_reuse` (stonehearth_expanded_aifix; OFF until its in-game verify run)

Switch `mods.stonehearth_expanded_aifix.mob_reuse = true` (bench_run `-AiFixMods "mob_reuse=true"`).

Stock `radiant.entities.get_world_location` / `get_world_grid_location` (entities.lua:367-370 / 373-376) ask
`entity:get_component('mob')` on every call; the engine makes a new luabind userdata (holder: `std::weak_ptr<Mob>`,
pointer_holder 0x846b00) each time, which the GC then finds, finalizes and frees. The pet scan does the same per
citizen with `add_component('mob')`. The fix keeps the first mob object per Entity userdata in a weak-keyed table and
uses it again while the entity is valid.

Exactness:
- Only a valid Entity userdata uses the table: same luabind instance metatable as the root entity (luabind 0.9 gives
  every C++ instance one shared metatable) AND `entity.is_valid` is the Entity class's own function (read from the root
  entity) AND it answers true. Anything else - an invalid entity, a table, another class, a foreign userdata, nil, a
  number, a string - goes to the stock function itself (its answer or its error text, byte for byte).
- Entity::is_valid (0x1816600e0) = the entity's weak reference is alive, so a valid entity's C++ component map is the
  one it had. That map changes only through add_component (never replaces an existing component) and remove_component.
  Nothing removes 'mob': grep of stock 1.1.0.949, ACE 0.9.6.22c (its two variable remove_component callers take lists
  from JSON; no list names "mob"), the 57 Workshop items on the dev PC and our mods (2026-12-04).
- During a destroy, Lua components' destroy() runs with the entity still valid and its C++ components in place
  (radiant::om::DestroyEntity 0x180633520 -> 0x18062ac40 walks the Lua component map; the C++ map goes only with the
  entity); once the entity is freed, is_valid answers false and the stock function answers (nil).
- So the kept object wraps the C++ Mob that get_component('mob') would wrap now; its methods read that Mob's current
  state (a new Point3 per call, as stock). The kept object never leaves the functions: its identity is never seen.
  What changes is the number of component lookups and Lua objects (GC timing; allowed).
- The functions are replaced only while they are the stock ones (same_span). Code that copied them into a local before
  aifix applied (terrain_service, ACE water_signal / wilderness / restock_director / nearby_item_search when loaded
  earlier) keeps stock's: exact either way, only less gain. With ln_probe=1 the entities part stands down (ln_probe wraps
  those two functions at file load) and only the pet part runs; the log says so.
- Weak keys: an Entity userdata dies as before (offline test C), the kept object is a weak reference, so no C++ object
  lives longer. Cost side: a kept mob object of a dead Entity object is freed one or two GC cycles later than stock's
  (finalized keys are cleared a cycle late in 5.1), and the table is one more weak table for atomic() to clear and,
  once written in a cycle, re-traverse (lua_gc_weakcards): estimated 10-30k slots on the 405 save, ~0.5-1.5 ms more
  per atomic() (avg 29.4 ms, one per ~90 ticks in 190559). The "on" run reads gc_atomic_phase_total_ms_avg and
  gc_atomic_phase_weak_slots_avg for it.

Verify (`mods.stonehearth_expanded_aifix.verify = true`): every reused answer is also computed by the stock function;
the kept object's call is protected (a removed component's object would raise); stock's answer is returned on a
difference. Log: `mob_reuse: patched code is running (verify on)`, up to 5 `mob_reuse: VERIFY mismatch (...)` lines,
and every 1,000,000 calls `mob_reuse: N calls: H reused, K looked up and kept, M without a mob, S stock (not a valid
Entity; G of them kept entities found invalid); pet scan: P reused, Q kept[, X VERIFY mismatches]`.

## 3. Built: `pet_dist_sq` (inside pet_friend_scan; OFF until its in-game verify run)

Switch `mods.stonehearth_expanded_aifix.pet_dist_sq = true`. The citizen loop measures with
`pet_location:distance_to_squared(citizen_location)` (method looked up once per call on the same Point3) instead of
`(pet_location - citizen_location):length_squared()`: no difference Point3, no luabind operator dispatch, one lookup
fewer per citizen.

Exactness, instruction for instruction (dumpbin of x64\stonehearthd.dll 1.1.0.949):
- `__sub` for Point<double,3> (registration luabind_op_sub_964aa0 -> thunk 0x180017c5b -> 0x1809b3df0): three `subsd`
  (left - right per component) into a new Point3;
- `length_squared` (0x1809a2dd0): `mulsd` x*x, y*y, z*z, then `addsd` 0.0, `addsd` y*y, `addsd` z*z;
- `distance_to_squared` (0x1809a44c0, the registered Point<double,3> method): three `subsd` (this - other), the same
  three `mulsd`, the same `addsd` 0.0, y, z sequence. SSE2 scalar doubles, no FMA, the same thread (same MXCSR).
- So `pet:distance_to_squared(citizen)` is the same double as `(pet - citizen):length_squared()` bit for bit, and the
  `not (d > range_squared)` test (a NaN passes, as stock) decides the same. Nothing in stock, ACE or our mods replaces
  either Point3 method.

Verify: stock's expression is computed too and compared (NaN-aware); stock's value is used on a difference; log
`pet_friend_scan: VERIFY distance mismatch` (up to 5) and the count in the pet line, now every 5,000 calls (was 20,000;
a 15-minute 405 run makes fewer than 20,000).

## 4. Offline tests (luarun, DLL copies in the scratchpad, -Work C:\Dev\luat_lu26)

- `tools\luarun\tests\mob_reuse_test.lua` (new, in run_list): the REAL stock entities.lua functions at their own lines
  against the fixed ones on a luabind-shaped fake engine (one shared instance metatable, a new userdata per push, weak
  component objects that raise once freed, get_component on a destroyed entity answers nil). A: off by default / with
  false, on with true, AOC, non-stock functions (pet part only), no root entity yet. B: 40 random worlds, 50,429
  calls (entities moved / NaN / fractional / destroyed / re-pushed / given a mob later; another class with the same
  member names whose answers change; a foreign-metatable userdata whose is_valid IS Entity's; a plain userdata; a
  table; nil; a number; a string): every answer and error text equal; component lookups 24,016 vs 40,325, engine
  objects 39,043 vs 55,352; counters add up. C: the table is weak. D: a removed mob (freed, or kept alive elsewhere):
  without verify the dependency shows; verify finds both and answers as stock; verify with nothing outside: 0
  mismatches. Mutants caught (each FAILS): no_valid_check, no_meta_check, no_class_check, grid_reads_loc,
  verify_returns_got.
- `tools\luarun\tests\pet_friend_scan_test.lua` (now in run_list; new section I): B / C again with engine-shaped
  citizens (shared-metatable userdata) plus "ghost" citizens of another class whose mob answers change; with both
  switches on, with pet_dist_sq off, with mob_reuse off; citizens placed at exactly the range (d == range^2, incl. a
  0.000001 offset) and NaN locations; every answer equal (9,008 + 8,932 + 4,512 answers), 448k / 468k mob objects
  reused, no ghost kept; verify finds a replaced mob and a distance_to_squared that differs and answers as stock.
  Mutants caught: pet_ge, pet_keep_any, pet_dist_self, pet_dist_verify_keep.
- Whole suite at 52fbdaf (`run_tests.ps1`, both DLL copies, ACE 0.9.6.22c, -Work C:\Dev\luat_lu26; run in three parts
  around the game slot): 249 runs PASS, 0 FAIL, 1 SKIP (material_memory_test: needs -MatEntries, as in every default
  run). After PATCH 190 (section 7): the 57 tests that load stonehearth_expanded_ace_server.lua plus switch_rule_test
  again: 116 runs PASS, 0 FAIL, 1 SKIP (material_memory_test, as above).

## 5. Expected gain (405 save, 4x) - estimates until the runs below

Per avoided Mob object: get_component's C++ work (name -> component, Entity::GetComponentLocked) + luabind push
+ finalizer (190559: 30 s of finalize steps for 154 M userdata, ~0.2 us each) + its share of sweep / mark: ~1.0-1.2 us.
Per avoided difference Point3: luabind operator dispatch (~0.6-0.9 us, lb census 12-03) + the object (~0.5 us) + one
method lookup: ~1.1 us. The pet scan looks at ~300-500 valid citizens per tick on the 405 save (stock scan 2.50 ms/t at
~5 us per citizen, scaling study; fewer than 20,000 calls per 15-minute run).
- pet part (mob_reuse + pet_dist_sq): ~2.2 us x 300-500 = **~0.6-1.1 ms/t**;
- entities part (mob_reuse): ~250-500 calls/t reach the replaced functions, hit rate unknown (fresh Entity objects from
  engine callbacks miss; a miss costs ~0.4 us more than stock): **~0.1-0.25 ms/t** at a 50-80 % hit rate;
- together ~0.7-1.3 ms/t of the ~37.4 ms/t Lua update (2-3.5 %), plus ~1-2k fewer Lua objects per tick for the GC.
On the 405 town ticks/s is held by deadline-bound pathfinding (RS1 405 runs: Lua -1.8 ms/t, ticks/s unchanged), so the
gain shows as Lua update ms/t, server busy and fewer long updates, not as ticks/s.

## 6. Runs needed (through the coordinator)

1. **Verify run (before default-on):** this branch merged on main; a copy of the 405 save (1794999000400), 4x, 900 s,
   player feature set, `-AiFixMods "mob_reuse=true,pet_dist_sq=true,verify=true"`. Read stonehearth.log:
   `mob_reuse: applied` and `mob_reuse: patched code is running (verify on)`; `pet_friend_scan: patched code is running
   (... mob objects reused; distance_to_squared; verify on)`; NO `VERIFY mismatch` / `VERIFY distance mismatch` lines;
   the last `mob_reuse: N calls ...` line (hit rate = reused / (reused + kept); if it is below ~40 % the entities part
   is not worth it and should get its own switch) and the last `pet_friend_scan: ... 0 VERIFY mismatches, 0 distance
   VERIFY mismatches` line; 0 script errors; the town plays normally (pets still visit citizens).
2. **Plain "on" run:** same save and settings, `-AiFixMods "mob_reuse=true,pet_dist_sq=true"` (no verify), against
   20261204_190559 / 20261204_175736 (Lua update 38.0 / 39.4 ms/t, 14.35 t/s) with the base-game column. Read Lua update
   ms/t, server busy, gc_step_alloc_ms_per_tick, gc_step_freed_userdata, updates >= 100 ms.
3. Optional ranking run (no fix decision depends on it): the 405 save, 4x, 900 s, `sampler=1` (ln_probe off, so the
   fixes stay applied) for a fresh per-function split of the current Lua update.
4. **mining_tostring_cut (section 7) verify run:** the 200 benchmark save (the one of c4_ours_200_4x / rs1_check_200_4x:
   its miners dig all the time; the 405 town hardly mines), 4x, 900 s, player feature set,
   `-StonehearthMods "stonehearth_expanded_mining_tostring_cut=2"` (it can share the run with item 1's switches:
   `-AiFixMods "mob_reuse=true,pet_dist_sq=true,verify=true"`). Read stonehearth.log: `mining_tostring_cut: applied`
   and `mining_tostring_cut: on (roll_loot (ace_mining_service.lua), roll_loot (ace_loot_table.lua), mine_point
   (ace_mining_zone_component.lua), _mine_block (ace_dig_adjacent_action.lua): ...; VERIFY ...)` with no "left as they
   are" and no "does not see the class function"; `mining_tostring_cut: patched code is running`; the last counter line
   `N loot pretty-prints skipped (...); verify: M pretty-prints made anyway, 0 raised, 0 level changes` with N in the
   thousands; no `VERIFY:` lines; 0 script errors; miners still drop their loot.
5. **mining_tostring_cut "on" run:** the same save and settings with `=1` (no verify) against the newest 200-save 4x
   timing run on main, base-game column (c4_base_200_4x). Expected: Lua update -0.3 to -0.45 ms/t.

Also recommended from earlier work (no new build): `lua_fastpaths=7` default on (verified in game, run 165248: 1.16
billion fast C calls, ~0.2 ms/t, "worth keeping"; hook\features.ini + packaging\features.player.ini), and one
task_listen_index verify + on run on the 405 save (sized only on the 100 save so far).

## 7. Built: `mining_tostring_cut` (stonehearth_expanded_ace PATCH 190; OFF until its in-game verify run)

Switch `mods.stonehearth.stonehearth_expanded_mining_tostring_cut` = 1 (on), 2 (verify), default 0 (bench_run
`-StonehearthMods "stonehearth_expanded_mining_tostring_cut=1"`). An ACE fix, so it lives in stonehearth_expanded_ace.

**Finding.** For every block a miner digs, four ACE 0.9.6.22 functions log the loot with
`log:detail(..., radiant.util.table_tostring(loot), ...)` (one `log:debug` in `_mine_block`):
AceMiningService:roll_loot (ace_mining_service.lua:23), AceLootTable:roll_loot (ace_loot_table.lua:356, again for each
loot bag inside), AceMiningZoneComponent:mine_point (:336 / :340) and AceDigAdjacent:_mine_block (:72). Lua evaluates the
arguments before the call, so the pretty-printer (stock radiant/lib/util.lua:288-395: 4 closures, a line table, string
joins, a gsub) runs for every roll even though the logger's `detail` / `debug` is `function () end` at the game's log
level. Sampler, 200 save at 4x: the table_tostring family is 0.31 ms/t in 20261203_215629 (by caller: loot table 0.090,
service roll 0.099, mine_point 0.073, _mine_block 0.044) and 0.42-0.45 ms/t in 20261127_135808 / 20261128_152552; none of
these lines is in those runs' logs. On the 405 town 0.05-0.06 ms/t (little mining).

**Patch.** The four functions become copies of ACE's, line for line, except that each of the five log lines runs only
when it is written (or when table_tostring is no longer stock's); otherwise the pretty-prints are skipped. Each function
is replaced only if it is ACE 0.9.6.22b / c's (same_span; the four files are identical in 22b and 22c; 0.9.6.21b differs
and is not accepted); the others are left as they are and the log names them.

**Exactness.**
- "Written" is a constant per logger: ACE's file-level loggers (`create_logger('mining')` / `('loot_table')`, categories
  `stonehearth_ace.mining` / `stonehearth_ace.loot_table`, as PATCH 53's `stonehearth_ace.follow_path`) get their level
  functions once from `Log.get_log_level(category)`, which caches its first answer for the session (LOG_LEVELS is
  written only there); nothing calls `set_log_level` on them (file locals; `return_logger` is never called). The copies
  log through a logger made the same way (ACE's category, no prefix / entity, that level), so a written line has the
  same category, level and text.
- What is skipped has no effect: table_tostring reads with ipairs / pairs (raw in 5.1), calls tostring on leaves and
  non-string keys, and builds strings. Its arguments here are ACE's loot tables: uri -> { quality -> count }, a list of
  `{ uri, options = deep copy of JSON }`, a landmark loot table or nil: strings, numbers, booleans and plain tables, so it
  cannot raise. Only fewer Lua strings / closures / tables are made (GC timing; allowed).
- Everything else is ACE's text with ACE's file-level values (`_radiant.csg` Point3 / Cube3 / Region3; loot_table,
  landmark_lib and build_util as `radiant.mods.require` gives them: the tables ACE's require gives, the ones these
  functions are installed in). Method and field lookups stay at call time as in ACE.
- One visible difference outside game results: an error raised inside a copy (ACE's own, e.g. its `pairs(nil)` for a
  landmark block without loot in a town with the strength bonus) names stonehearth_expanded_ace_server.lua and its line
  instead of ACE's file; the text after that is the same.

**Verify (2).** The skipped pretty-prints are made anyway with the stock function and dropped; one that raises is
counted, logged (`mining_tostring_cut: VERIFY: a skipped pretty-print (line N) raised: ...`) and raised again, as ACE
would raise it, so verify behaves as ACE in every case; a category whose level changed after the load is counted. A
once-a-minute line: `mining_tostring_cut: N loot pretty-prints skipped (service roll a, loot table b, landmark c, mined
point d, mined block e), W lines run as ACE's[; verify: M pretty-prints made anyway, R raised, L level changes]`.

**Offline test** `tools\luarun\tests\mining_tostring_cut_test.lua` (in run_list). It loads the real radiant log.lua, the real
stock table_tostring at its own lines, the four real ACE 0.9.6.22c files and the real mod file.
- A: off by default, with 0, and with a bad value; on with 1 and 2; AOC; one ACE file moved (the other three patched);
  all four moved; table_tostring not stock's; a service instance with its own roll_loot (reported).
- B: five log settings: all lines off; only the DEBUG line; all on; loot table on / mining off; mining on / loot table
  off. Every other category is at the other level. 40 seeds x 25 digs each, through _mine_block -> mine_point ->
  service roll -> loot tables (each_of / some_of, spawns, nested bags, a bag that holds itself: ACE's log:error line,
  landmarks, strength bonus, zone / ladder / validity cases).
  - The same calls, results, log lines (category, level, text) and errors as ACE (error position aside).
  - table_tostring runs 10,080 times instead of 23,131, and 0 times when no line is written.
- C: table_tostring replaced after the load: every line runs as ACE's.
- D: verify.
  - The same count of pretty-prints as ACE, 0 raised.
  - Loot whose pretty-print raises (a userdata with a raising __tostring; never in game): verify raises ACE's error;
    on (1) skips it (outside the argument).
  - A level change is counted.
- E: the counter line.
- F: the copies in the mod file compared with ACE's file text line by line. Only the header and the five guarded lines
  differ; each guarded line holds ACE's line unchanged and passes the same arguments.
- Result: PASS on both DLL copies.
- 8 mutants fail it: write_inverted, no_tts_check, wrong_loot_category, logger_sub, verify_no_reraise,
  debug_as_detail, copy_changed, bonus_twice.

**Expected gain:** 0.3-0.45 ms/t of Lua update on the 200 save at 4x (the whole measured cost; the log calls stay), less
at 1x; ~0.05 ms/t on the 405 town. **Verdict: worth it** for the 200 benchmark save (a pure skip of dead work, 1-2 % of
its Lua update), after its verify run (section 6 item 4).
