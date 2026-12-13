# lb_census: luabind boundary census (1.1 items 23 / 26, step 1)

Status 2026-12-03: **built and tested offline, not yet run in game.** Measurement only; `lb_census=0` by default (dev
and player features). Code: `hook\src\lb_census.h` (own header; hook-up in `stonehearth_expanded.cpp` = switch, install,
summary call). Offline test: `hook\test\lb_census_test.cpp` (`hook\test\build_lb_census_test.cmd`). Branch `lb-census-1-1`.

## 1. Why

The items 26 + 23 ranking (2026-12-03) found no single Lua cost centre above ~16 % of the Lua update; the cost of
timers, effects, item searches and the thin entity helpers is the engine / luabind calls they make (verdict of
`lua_native_ports.md`: exact Lua->C ports do not pay). The luabind rows of `ai_cost.md` 1a / the ranking's table 2 are
all from **1x** native profiles of 11-22, the userdata census (275k new udata/s) is from 11-17, and nothing counts
how often each boundary path runs. This probe gives those counts per server tick, by class / operator / key / caller, so
the next exact cuts (step 2: `lua_cpcall` closure reuse; the `==` / `~=` operator fast path; class-lookup memo; ai_rp v2)
can be ranked by calls x cost instead of guessed.

## 2. What is counted (server Lua thread; other threads only as one total per family)

| family (`summary.txt` / tsv) | site | key | what it is |
|---|---|---|---|
| `objrep_new` | luabind `push_new_instance` 0x10DAA70 (L, class_rep*) | class name (class_rep +0x20) | every new luabind instance (object_rep, 0x40-byte userdata): the "new object_rep" row (1x: 1.11 % incl) and the per-object share of GC |
| `objrep_fin` | luabind `destroy_instance` 0x10D9F00 (the instance `__gc`) | class of the object_rep at index 1 (+0x28) | finalizations (the finalizer row, 1x: 2.18 % incl with lb_fin_skip off; lb_fin_skip=1 still runs the function) |
| `operator` | luabind `dispatch_operator` 0x10DA030 | operator (upvalue 1) + class or Lua type of argument 1 and 2, e.g. `__eq Entity Entity`, `__sub Point3 Point3`, `__sub Point3 <number>` | Lua operators on luabind objects (1x: 1.62 % incl). `a ~= b` compiles to the same `OP_EQ`, so `__eq` counts `==` and `~=`; raw-equal operands never reach it |
| `cpcall` | the engine's import of `lua_cpcall` | caller RVA + function RVA | every engine `lua_cpcall`; in Lua 5.1 each makes a new C closure (step 2's subject: event dispatcher 0xFEEBE0 per listener, ExecutionFrame ProtectedCall 0x1031950, ...) |
| `luaL_ref` / `luaL_unref` | the engine's imports | caller RVA | registry references (`luabind::object` handles 0x1E3060 / 0x1E2FC0 make two per handle: value + thread). With fast_ref=1 they are still counted (the import is wrapped, the DLL's fast path runs below) |
| `index_class` | luabind `get_instance_value` 0x10DA2C0 (the instance `__index`) | class | member / method lookups on luabind instances (1x: 1.33 % incl) |
| `index_key` | the same | class + key (`Entity.get_component`, `Point3.x`, `Entity.[number]`) | which lookups a class-lookup memo (survey #7) or a cached method would serve |

What already exists and is **not** counted again (read it from the same run):
- luabind pcall wrapper 0x10D6240: `pcall_reuse` (on by default) logs `pcall_reuse (server thread): N calls (X per tick) ...`
  in hook.log every minute (4,468/tick on Beta 4 4x).
- Lua function time: `ln_probe=1` -> `lua_native_probe.tsv` (the 4x run `lua_native_ports.md` section 5 asks for).
- Time per native row: `native_prof=2` (0x10DAA70, 0x10D9F00, 0x10DA030, 0x10DA2C0, 0x1E3060, ...).
- Overload scoring: `lbd_cache=2` (measured: no-go, `luabind_dispatch.md`); C++ throws: `exc_census`; Lua callbacks per
  phase: `phase_diag` (`lua_callbacks.tsv`). `lb_fin_skip=2` counts finalizations in total only; `objrep_fin` is by class.

## 3. Mechanism and exactness

- The four luabind sites are entry hooks (`install_hook`) after a 16-byte check of each prologue (TDS 0x5C33BC76;
  stolen bytes = whole, non-RIP-relative instructions: 10 / 6 / 10 / 6). `dispatch_operator` also needs the bytes of
  `get_instance` 0x10DA210 (it is called to tell instances from other values, the same test the engine makes). A site
  whose bytes differ logs `lb_census: NOT applied (<site>: engine bytes differ)` and the other families still count.
- The `lua_*` families patch the engine's import table entries (like `lua_native.h` does for `lua_load`): the Lua DLL is
  **not changed**, so it works on the original DLL and on ours, and adds nothing when off. A missing import logs
  `lb_census: NOT applied (engine import <name> not found)`.
- `destroy_instance`: installed after `lb_finalize.h`. lb_fin_skip=1 (default) patches 0x10D9F29 inside the function and
  checks the prologue before; the census entry hook covers 0x10D9F00..05 only, so both work (tested). With
  lb_fin_skip=2 (verify hook on the same prologue) the census family stands down.
- Every hook counts and then calls the engine's original with the same arguments; nothing is pushed or left on the Lua
  stack (the census reads `lua_touserdata` / `lua_type` / `lua_tolstring` of a value that is already a string, so a
  number key is never converted). It allocates no Lua memory, so GC timing is the same. Lua errors (C++ exceptions)
  pass through the hooks unchanged.
- Tables: one open-addressing table per family (4096 / 2048 slots; `index_key` 32768), written only by the server Lua
  thread (no lock, no interlocked op), read by the snapshot thread (key published after the name). A full table (3/4)
  still counts the event in the family total (`*_table_full`). Names are copied once per key (class names read with SEH
  guards; keys sanitized to one TSV field).

## 4. Cost

- **Off** (`lb_census=0`): `install()` returns at once: no hook, no allocation, no per-call cost.
- **On**: ~7.2 MB of tables (committed at install). Per counted event: the hook jump + trampoline (a few ns) plus the
  counting. Offline (warm caches, `index_*`): ~17-19 ns per lookup. `operator` events also call `get_instance` twice
  (two metatable reads, est. 50-100 ns). In game the run itself reports the sampled self cost: 1 event in 256 per family
  is timed with rdtsc -> `lb_census_<family>_ns_per_event` and `lb_census_overhead_ms_per_tick` (the jump is not in it).
  Expect on the order of 1-3 % of the Lua update at 4x on the 200 save, so **the run is not a timing run**: its
  ticks/s and lua_update are not compared with benchmarks.
- With `native_prof=2` the counting shows up as hook-module rows (`hk_index`, `hk_op`, ...); the engine rows
  (0x10DA030 incl etc.) keep their meaning because the original body runs below the hook frame.

## 5. Output

`summary.txt` (every 10 s; per tick = since the first snapshot with game ticks, so the load is mostly excluded):
- `lb_census` 1/0, `lb_census_sites` (families that count), `lb_census_ticks`
- per family: `lb_census_<f>_per_tick`, `_total` (since that base), `_all_run` (since install), `_table_full`,
  `_other_threads`, `_ns_per_event`, and `lb_census_<f>_top01..10` = `name <tab> count <tab> per_tick` since the base
- `lb_census_overhead_ms_per_tick`

`lb_census.tsv` (appended about once a minute): `t_s game_ticks ticks_in_minute family rank key count per_tick cum_count`.
Per family a rank-0 `#total` row (count in the minute, cumulative count, table full / other threads) and then the
minute's top 25 keys (top 50 for `index_key`). The first rows cover everything since install (loading included).
**Measure-window rate** of a family = (cum_count of its `#total` row at the window's end - at its start) / (game_ticks at
the end - at the start), e.g.:

```powershell
$r = Import-Csv runs\<run>\lb_census.tsv -Delimiter "`t" | Where-Object { $_.rank -eq '0' -and $_.family -eq 'cpcall' }
$a = $r | Where-Object { [double]$_.t_s -ge <window start s> } | Select-Object -First 1; $b = $r | Select-Object -Last 1
([double]$b.cum_count - [double]$a.cum_count) / ([double]$b.game_ticks - [double]$a.game_ticks)
```

(the `t_s` clock is `ms_since_start` like `timeline.tsv`; the window start is in bench.txt / timeline.)

## 6. Offline test (`hook\test\build_lb_census_test.cmd`, 2026-12-03)

Real `stonehearthd.dll` image (mapped without imports) + both Lua DLLs (copies of the dev copy's original and ours):
- A: the four sites are asked for at their RVAs with the real prologues and stolen sizes, the three imports are found,
  lb_fin_skip=1's patch at 0x10D9F29 does not disturb the `destroy_instance` site, `lb_census=0` installs nothing.
- B: one changed byte in each checked prologue (4 sites + `get_instance`) -> that family `NOT applied`, the rest counts.
- C: hooks on a real Lua state with luabind-shaped instances (0x40-byte userdata, class_rep +0x20 name, metatable [1]
  tag, `__index` / `__gc` / operator closures with luabind's upvalues): exact counts by class / operator / key, raw-equal
  `==` not counted, the engine stand-ins see the same stack (a number key stays a number), other threads only in
  `*_other_threads`, `cpcall` / `ref` / `unref` return the real API's results, summary keys and tsv rows / deltas.
- D: a writer (300k events over 40k keys, more than the table holds) and a reader writing summaries at once: stored +
  table-full = total, names intact, the table stops at 3/4.
- **PASS, 79 checks, on both Lua DLLs.** Planted bugs fail it: `tolstring` on number keys, finalizations without
  their class, a lookup that misses known keys.

## 7. The in-game run (coordinator)

One run, **not a timing run**, on main + this branch (hook DLL rebuilt; the Lua DLL is unchanged):

```
tools\bench_run.ps1 -Name lbcensus_200_4x -Playtest -SegmentHeap -SaveId <the 200 save of c4_ours_200_4x> -Speed 4 `
    -MeasureSeconds 900 -Set "native_prof=2,ln_probe=1,lb_census=1"
```

Check before reading numbers: hook.log has `lb_census (...): ON (objrep_new,objrep_fin,operator,cpcall,luaL_ref,
luaL_unref,index_class,index_key)` and no `lb_census: NOT applied`; the game loaded and ticked (summary.txt
`lb_census_ticks` > 10,000); 0 asserts. Base-game column: from `c4_base_200_4x` (the census does not run there; the
base-game side only frames the timing rows). The same run also gives the first **4x native profile** on current main
and the **4x ln_probe** table.

## 8. How the numbers decide (measure-window rates, section 5)

**Step 2, `lua_cpcall` closure reuse in our lua-5.1.5.dll** (generalises pcall_reuse; GC-timing class, switch + count mode):
- `cpcall` < ~1,000 calls/tick -> **drop step 2** (the note's rule: thousands fewer closures per tick is the gain).
- >= 1,000/tick: look at the top callers (caller RVA + function RVA). Reuse works per (Lua state, C function), so it
  pays when a few fixed functions carry most calls (event dispatcher 0xFEEBE0 region, ProtectedCall 0x1031950). Estimate
  = calls/tick x ~0.15 us (one C closure + its GC share); build it if that is >= ~0.15 ms/tick.

**`==` / `~=` fast path for engine classes in `dispatch_operator`** (exact only if the class's `__eq` is checked to be the
engine's own C function on every call):
- N_eq = the `operator` rows `__eq <class> <class>` with luabind classes on both sides (per tick); N_op = the whole
  `operator` family per tick.
- c = native_prof inclusive time of 0x10DA030 at 4x (ms/tick = incl % x server-thread ms/tick) / N_op = cost per call.
- Estimated saving ~ 0.5 x c x N_eq (the class-table `gettable`, `lua_insert` and the call through the operator's
  luabind function object go; the compare itself stays). **Go if >= ~0.2 ms/tick**, else drop.
- If both qualify, the larger estimate goes first. Neither changes logic; both get a verify mode and a plain "on" run.

**The other families** feed the "next after these" list:
- `objrep_new` / `objrep_fin` by class: which types make the object churn at 4x now (replaces the stale 11-17 udata
  census); CompoundAction / AIContext counts size ai_rp v2.
- `index_key` / `index_class`: whether a class-lookup memo (survey #7) has a small hot key set (top 10 keys >= ~80 % of
  lookups) - the cost per lookup comes from the 0x10DA2C0 native row / `index_class` count.
- `luaL_ref` / `luaL_unref` by caller: the gameplay share of fast_ref's path (0x1E3060 / 0x1E2FC0 callers).

## 9. Runs and what came of them
- **12-03** `runs\20261203_144114` (`docs\probe_check_20261203.md`): the first run. Decisions: step 2 `cpcall_reuse` GO and
  the `==` fast path `eq_fast` GO; both built, verified in game and ON by default since 12-03.
- **12-05** `runs\20261205_051853` (night runner, `night_queue_20261205.md` item 14): refresh with both on.
- **12-11 13:31** `runs\20261211_133146` (main 3258bb0f + ACE 0.9.6.23, copy of the 200 save, 4x, 900 s, -Playtest
  -SegmentHeap, `native_prof=2,ln_probe=1,lb_census=1,discord=0`): refresh on the 1.1 main. Valid: `lb_census (...): ON`
  with all 8 sites, 14,404 census ticks, 0 asserts. 15.61 t/s with the census (4.55 ms/t of it) and the sampler: not a
  timing number.

| per server tick (measure window) | 12-03 | 12-05 | 12-11 |
|---|---|---|---|
| lua_cpcall | 1,877 | 1,863 | 1,999 (two callers: 1,388 + 611) |
| operators (dispatch_operator) | 1,315 | 1,161 | 1,266 |
| `__eq` Entity / Point3 | 454 / 303 | 290 / 322 | 359 / 337 |
| objrep_new (Entity, Point3, AIContext) | 9,045 | 8,684 | 9,066 (2,255, 1,746, 940) |
| index_class (top key Entity.get_component) | 19,429 | 18,375 | 19,269 (3,295) |
| luaL_ref / luaL_unref | 78,633 / - | 60,284 / - | 64,857 / 64,692 |
| dispatch_operator 0x10DA030 inclusive | 1.95 % | 1.75 % | 1.77 % |

Read with section 8 (12-11):
- cpcall: 1,999/tick, still step 2 territory, and step 2 is on: `cpcall_reused` 27.0 M in the run. Nothing new to build.
- `==`: eq_fast answered 2.74 M of 10.07 M `==` / `~=` fast (27 %); **7.34 M (73 %) went "after a GC step"** (12-05: 75 %).
  At ~0.9 us per operator call (1.77 % of the server thread / 1,266 calls per tick) that is still ~0.2-0.3 ms/t at 4x:
  the open item from 12-05 stays (can the continuation after a GC step stay exact on the fast path?).
- index_key: the top 10 keys are 58 % of the lookups (rule: >= 80 %): no small hot key set, the class-lookup memo
  (survey #7) stays dropped.
- luaL_ref: 87 % from 10 callers, 63 % from the 0x1E2FC0-0x1E30CC region (fast_ref's path).
- ln_probe's top row: `time_tracker_controller.lua:set_now` 84.5 s inclusive over the run (42,921 calls, ~2 ms each;
  probe time included), then events.lua:listen 17.2 s, item_search _call_found_cb 17.8 s, pet_lib get_friends_nearby
  12.1 s (1.8 ms a call). For the "next after these" list.
- **Worth it:** as a refresh, yes (cheap, confirms both built decisions hold on 1.1 and ACE 0.9.6.23). No new build
  follows from it; the eq_fast GC-step share is the one open lead.
