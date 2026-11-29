# ACE building cost checks (roadmap section 8) - measurement and exact cache

## What runs
ACE's `collect_building_material` action (`ai/actions/fabrication/collect_building_material.lua`, workshop 1577375188,
ACE 0.9.6.21b) is thought about by every hauler for every material of every building in progress. Its `check_fn`
(line 31-49) runs once at start and again on **every** `stonehearth:build2:costs_changed` / `building_resumed` event of
that building, for every thinking instance:
`building_comp:currently_building() and building_comp:get_remaining_resource_cost(entity)` (line 32).
`AceBuilding:get_remaining_resource_cost(entity)` (`monkey_patches/ace_building.lua:123-149`) builds a new table: for each
material still needed, the cost minus every other hearthling's registered drop-off of that material (lines 130-143:
a loop over all registrations). `costs_changed` fires after every structure change (stock `building.lua:250`) and every
new registration (ACE line 162), so the same sums are redone for every listener between two changes.

Note: the game loads ACE from the workshop smod (`steamapps\workshop\content\253250\1577375188\stonehearth_ace.smod`,
April 2026). The unpacked `C:\Dev\Stonehearth\mods\stonehearth_ace` folder is an older copy with different line numbers
(the run's stacks match the smod).

## Measurement: night_final_200 (run 20261119_040633, 200 save, 986 s, 19.08 t/s)
Lua sampler (`lua_stacks_all.tsv`, `lua_stacks_slow.tsv` = updates >= 50 ms, `slow_stacks.txt` = top 12 stacks per stall):
| | whole run (265.1 s Lua update) | updates >= 50 ms (482, 44.2 s) |
|---|---|---|
| stacks with ace_building / collect_building_material frames | 16.8 s (6.3 %) | 5.7 s (12.9 %) |
| top frame `get_remaining_resource_cost` | 8.9 s | 2.9 s |
| of which the registration loop, lines 130-143 (what the cache removes) | **7.9 s (3.0 %, 0.45 ms/tick)** | **2.6 s (5.8 %)** |
| top frame `currently_building` + stock `in_progress` | 2.3 s | 0.7 s |
| check_fn lines in collect_building_material | 2.5 s | 0.8 s |
Sample spacing on the loop lines is 414 us/sample vs 431 for the whole run, so the whole-run figure is real loop time.
Updates >= 100 ms (110, 19.5 s): the loop lines show up in the top-12 stacks of 29 of them (731 ms, 3.7 %), but 474 ms
of that is six single samples of 43-91 ms on one line (e.g. 87.5 ms on line 134, a table read) - time outside Lua
(engine work or a GC step between event callbacks) charged to whatever line ran next, not ACE's loop. Expect the cache
to cut Lua time ~3 % overall and ~6 % inside >= 50 ms updates; the count of updates >= 100 ms should drop only a little.
AOC's README lists nothing for this check (README only; no AOC code read).

## Fix: `stonehearth_expanded_acefix` PATCH 6 `building_cost_cache` (on by default since 2026-11-19, see the verdict below)
`mods.stonehearth.stonehearth_expanded_building_cost_cache` = 1 on, 2 verify (bench_run `-StonehearthMods stonehearth_expanded_building_cost_cache=N`).
Per building, the "everyone subtracted" amount per material is computed once (the same subtractions in the same pairs()
order as ACE) and reused until something changes:
- keyed on the identity of `_sv.resource_cost` and `_registered_materials_to_be_banked` (stock only ever assigns new
  resource_cost tables: building.lua:37/279/390/646; ACE's activate assigns a new registered table) and on each
  material's cost when built (a changed or new value rebuilds - covers unknown in-place writers of resource_cost);
- the only in-place writers (grep of all ACE Lua: ACE `register_material_to_be_banked`, `unregister_material_to_be_banked`,
  `try_bank_resource`, `_calculate_remaining_resource_cost`) drop the cache before and after they run (return values
  passed through);
- a caller with its own registration for a material gets ACE's loop for that material (skipping its own entry).
So every amount is the bit-identical float ACE computes, the result has the same keys in the same insertion order, a
new table per call, and ACE's own `_sv` table back when nothing is needed. Applies only if all five functions are exactly
ACE 0.9.6.21b's (file + line span). Verify mode runs ACE's function and the cached one on every call, returns ACE's
result and logs `building_cost_cache: MISMATCH n (...)` (first 20); every 100,000 calls it logs
`building_cost_cache: N calls, N cache builds, N own-registration recounts, N mismatches`.

Offline test `tools\luarun\tests\building_cost_cache_test.lua` (real workshop ace_building.lua mixed into a fake stock
Building with stock's recalculation; both Lua DLLs): off by default / with 0; 200 random sequences x 3,000 steps
(register / unregister / bank / spend / structure progress / new cost table / new registered table / unknown in-place
cost writes; fractional costs): **191,898 queries identical to ACE including pairs() order** (90,562 by a hauler with
its own registration, 5,603 empty); 300,000 queries without a change build the cache once; verify mode 47,671 queries,
0 mismatches, and a registration written behind the wrappers' back is caught (MISMATCH logged, caller gets ACE's
value); moved ACE function -> not applied. Per call with 12 materials x 720 registrations: plain Lua 18.8 -> 1.6 us,
LuaJIT DLL 3.0 -> 0.7 us. skip_full_chunks_test (also loads stonehearth_expanded_acefix) still passes.

Not covered: an unknown writer of the registration tables outside ACE's four functions would leave the cache stale
(verify mode is there to catch it in game). `currently_building` / check_fn overhead (~4.8 s whole run) stays: it is the
number of listeners per event, not the sums.

## Game runs (to do, via the memory chat)
1. verify: 200 save 15 min, `stonehearth_expanded_building_cost_cache=2` -> expect `building_cost_cache: applied`, `verify mode on`,
   `patched code is running`, counters, **0 MISMATCH**.
2. on: 200 save 15 min, `stonehearth_expanded_building_cost_cache=1`, compare with night_final_200 (20261119_040633): ticks/s, Lua
   updates >= 100 ms (110), Lua update total (265.1 s), loop lines 130-143 in `lua_stacks_all.tsv` (7.9 s).

## Game runs v1 (2026-11-19 morning, main's acefix deployed, door_frc active in both)
| | night_final_200 (040633) | bcc_verify_200 (080138, =2) | bcc_on_200 (081818, =1) |
|---|---|---|---|
| ticks/s | 19.08 | 19.09 | 19.06 |
| Lua update ms/tick | 14.89 | 14.78 | 14.64 |
| Lua updates >= 100 ms | 110 | 115 | 114 |
| get_remaining_resource_cost (Lua sampler, whole run) | ACE 8,895 ms | ACE 5,943 + cached 3,488 + compare 1,388 + wrapper 2,655 | cached 5,582 + wrapper 1,764 + first-run check 432 = **7,778 ms** |
| collect_building_material / currently_building | 2,497 / 1,631 ms | 1,633 / 984 ms | 2,404 / 1,476 ms |
Verify: 1.9 M calls, 3,036 cache builds, 153,992 own-registration recounts, **0 mismatches** (0 MISMATCH lines), 0 script
errors. Exact - but the gain is only ~1.1 s of 8.9 s (-13 %) on the function and -0.25 ms/tick Lua update overall, inside
run-to-run noise (the verify run, doing more work, also came in below night_final). The estimate before the runs was
wrong: the registration lists are short, so ACE's inner loop was not the cost. The cost is the call volume (1.8-1.9 M
calls in 15 min, ~2,000/s from the check_fn fan-out) times the per-call work over the materials plus a new table, and v1
kept that loop (with a per-material cost check), added a wrapper frame and called a first-run closure on every call.
Verdict v1: exact, gain too small to call it tested-good; not made a default.

## v2 (2026-11-19, same switch)
Per cache version: the finished answer for callers without a registration of their own as a flat list (ACE's pairs()
order, amount > 0), and the set of entity ids holding a registration in a needed material. Such a caller gets a fresh table
filled from the list (same keys, insertion order and values); a caller with a registration of its own takes ACE's loop as
before. No per-call cost check (only ACE's four wrapped writers and stock's new-table assignments write these tables: every
installed mod scanned - 55 workshop smods, the dev copy's unpacked / zipped mods; verify mode compared 1.9 M calls with 0
mismatches), no wrapper frame when verify is off (the class method IS the cached function), counters inline.
Offline (both DLLs): 191,908 random queries identical incl. order; verify mode catches a stale cache and an unknown
in-place cost write; synthetic 12 materials x 720 registrations: ACE 18.2 -> 0.8 us/call (plain Lua), 3.0 -> 0.4 (LuaJIT
DLL). The real gain needs a game run: bcc2_verify (=2) and bcc2_on (=1) on the 200 save against bcc_on_200 / night_final.

## v2 runs and verdict (2026-11-19 afternoon): on by default
| | night_final_200 (040633, ACE) | bcc2_verify_200 (103127, =2) | bcc2_on_200 (104803, =1) |
|---|---|---|---|
| ticks/s, Lua update ms/tick, Lua updates >= 100 ms | 19.08, 14.89, 110 | 18.99, 15.02, 104 | 19.02, 14.97, 122 |
| calls (counter, whole run) | (not counted) | 1.9 M, **0 mismatches** | 2.2 M |
| ACE's function / cached function (Lua sampler, whole run) | 8,895 ms / - | **6,810 ms / 3,329 ms** (same calls) | - / 6,354 ms |
| same, inside updates >= 50 ms | 2,929 ms / - | 2,565 ms / 1,229 ms | - / 1,615 ms |
| `currently_building` (one per check, a proxy for the check count) | 1,631 ms | 1,107 ms | 2,171 ms (+33 %) |
| script errors / asserts | 0 / 0 | 0 / 0 | 0 / 0 |

The verify run computes both answers for the same 1.9 M calls: the cached function costs **49 %** of ACE's (3.3 vs 6.8 s);
per check (against `currently_building`) bcc2_on is 2.9 vs ACE's 5.5 in night_final, the same ratio. bcc2_on did a third
more building checks than night_final (2.2 M calls), which is why its raw total (6.4 s) is closer to ACE's 8.9 s. At
night_final's volume the saving is ~4.5 s per 15-min run, ~0.25 ms/tick, ~1.7 % of Lua update time: real but below
what one run can show at tick level (Lua update ms/tick spans 14.64-15.02 over these runs). Exact (0 mismatches in 3.8 M
verified calls over v1 + v2, no errors), so per the rule for exact fixes it is **on by default** from now on:
`mods.stonehearth.stonehearth_expanded_building_cost_cache` = 0 (or false) switches it off, 2 = verify. Lines left in the cached
function (sampler, bcc2_on): the call counter / first-run check ~1.3 s, `next()` / `rawget` ~1.1 s, the result table
fill ~0.8 s; trimming the counters would save ~1 s more per run - not worth another run pair on its own.
