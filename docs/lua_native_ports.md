# Hot server-thread Lua moved into native C++ (lua-native branch, 2026-11-21)

Goal: find the hottest Lua on the server thread and replace the best candidates with native C++ in our hook, with the
same results and side effects (order of calls and events included). Code: `hook\src\lua_native.h` (own file);
offline test `hook\test\lua_native_test.cpp`; switches in `hook\features.ini` (`ln_*`, all off by default).

## 1. Where the Lua time goes (existing runs, main build)

Runs: segval_100 `runs\20261120_133506`, segval_200 `runs\20261120_131834` (1x, 15 min), seg4x_200
`runs\20261120_135138` (4x, 40 min; it also had the `stonehearth_expanded_hcprobe` diagnostic deployed, 3.4 % of its Lua).
Lua update: 9.6 ms/tick (100 save), 15.1 (200 save), 24.9 (200 save at 4x).

Caveats that decide what a port can win:
- **What the sampler measures.** It fires on the count hook every 1,000 VM instructions, records at most every
  0.25 ms, and charges the whole time since the previous sample (native calls included) to the line running then.
  So a function's total includes native work done just before its samples.
- **The bytecode is a small part.** In the native profile (`ai_cost.md` 1a), the interpreter is ~2 % of the server
  thread. GC is ~10 %, table lookups 4 %, and luabind per-call and per-object work ~5 %.
- **So what a port must remove.** It pays when it removes bytecode loops, table / closure / string garbage, or
  luabind calls. Replacing a Lua wrapper around one engine call does not.
- **The profile is a long tail.** 2,944 functions; the top one is ~4 % of the Lua update.

### 1a. Top functions (sampled ms per tick; 1x 200 save / 4x 200 save)

| function | 1x | 4x | reading |
|---|---|---|---|
| `PathFinderComponent:set_current_path` (pathfinder_component.lua:293) | 0.65 | 0.93 | **Port 1 (built; the probe later showed its real cost is 0.06 ms/tick, see 4.1).** Lines 297-298 (the `table.insert` copy of the remaining path, run on every path point reached) are the single hottest line of the whole update: 10.3 of 260 s sampled. O(n) per step, O(n²) per path. |
| `_start_stop_thinking` (task_action.lua:54) | 0.59 | 0.93 | Engine listener churn (AI chat, Fix 3 in `ai_cost.md`), not bytecode. |
| `find_reachable_entity_type` (item_finder.lua:11) | 0.43 | 0.57 | Line 17 builds the search key from 5 `tostring` calls, one per call. The rest is item-search set-up through the engine. |
| `get_remaining_resource_cost` (stonehearth_expanded_ace) | 0.38 | 0.09 | Our ACE mod; building-templates chat. |
| time tracker `set_now` / `set_timer` / queue | 0.52 | 1.0 | Per fired timer: 4 luabind calls and a new closure. `set_now` is span-checked by stonehearth_expanded_bugfix `clock_repair` (see 2b). |
| ACE restock_director (`consider_errand` ...) | ~0.6 | ~0.5 | Line 147 (lease check) for every errand on every restock think. Many of its functions are span-checked / patched by stonehearth_expanded_ace. |
| radiant `entities.lua` helpers | 0.58 (file) | 1.17 (file) | One `get_component` + one engine getter each; luabind cost (luabind-dispatch chat). |
| `pet_lib.get_friends_nearby` | 0.12 | 0.37 | Every citizen of every friendly player, ~6 luabind calls each. |
| ACE mining zone block geometry | 0.39 | 0.24 | Orchestrates engine Region3 operations: little Lua of its own. |

## 2. Mechanism (lua_native.h)

- **Where it hooks.** The engine compiles every Lua file with `lua_load` (CompileScript 0x747B80, through its import
  table) and runs the chunk at once with `lua_pcall(L, 0, LUA_MULTRET, 0)`. There is no setfenv between the two.
- **What the hook does.** An IAT hook on `lua_load`, for the files in `kFiles`:
  - keeps the source bytes the engine's reader delivers;
  - wraps the chunk in a C closure. The closure runs the chunk unchanged, then, on the server state only
    (`_radiant.sim` present), works on the table the file returns.
- **Ports** (`ln_<port>=1`). The field becomes a native C closure; upvalue 1 is the Lua original.
  - **Exactness guard.** A port applies only if the Lua function's own source text (its line span, `\r` ignored)
    hashes to the text it was written from. Another version of the file (a mod override, a patched copy) keeps its Lua.
  - **When.** At load, so code that caches the function in a local gets the port too.
  - **Fallback.** Every port runs the Lua original for any input it does not handle exactly.
  - **Verify** (`ln_<port>=2`): the native version runs first, then the Lua original, whose result wins. The results
    are compared and both are timed (`summary.txt ln_<port>_*`).
- **Probe** (`ln_probe=1`, measurement only). Timing wrappers record calls, inclusive time, exclusive time (minus
  nested probed functions), max and errors into `lua_native_probe.tsv`. The wrapper uses `lua_pcall` and re-raises
  the same error value, so only error reports differ.
- **Rule: no port of a span-checked function.** Our Lua fix mods check stock functions by source span
  (`same_span(fn, file, first, last)`) before they patch. A native C function fails that check, and the fix would
  stand down. So:
  - a port must not target a function on that list;
  - the probe wraps such functions only 100 server updates after load, once every fix has checked them.

### 2b. Span-checked functions (not portable without changing the fix mod)
From `mods\*\*_server.lua` (2026-11-21): time tracker `set_now`, `increment_now`; `EffectTracks.__init`; ai_component
`_on_position_changed`, `destroy`, `remove_personal_task_group`, `set_entity_state_is_stale`; ai_service
`create_filter_result_cache`; ipf_search `_start_pathfinder` / `_stop_pathfinder` / `_on_leased_solution_ready`;
find_path_to_entity `_on_position_changed`; ACE restock_director (19 functions), ace_building (5), find_target_observer,
game_speed_service, chunk / chunk_permits / scaffolding (buildfix), and others; `trace_grid_location` (tracefix).

## 3. Ports

### 3.1 `ln_scp`: PathFinderComponent:set_current_path (stock pathfinder_component.lua:293-306)
- **RC 3 (2026-12-12):** the round-3 fix path_stream_skip (baked into stock pathfinder_component.lua) changed
  set_current_path's text, so this port stands down (its text hash no longer matches; not re-hashed).
- **Stock:** a new table with `points[index..stop_index]` (`table.insert`, so nils are skipped), assigned to
  `self._sv.current_path`, then `self.__saved_variables:mark_changed()`, `return self`. Called on every path point by
  follow_path / chase_entity (stock) and ACE's `pursuing_changed_cb`.
- **Native:**
  - the same table, presized; `table.insert` of a nil is a no-op, so it holds the non-nil values in order;
  - the same assignment through `lua_setfield` (metamethods as the VM's SETTABLE);
  - the same `mark_changed` call.
- **Handled natively:**
  - self is a table holding a raw `_sv` table and a raw `__saved_variables` whose `mark_changed` lookup gives a
    function. That lookup is done before the assignment instead of after; it is a luabind method lookup with no side
    effects;
  - points is falsy, or a table without a metatable, with an integral index and a numeric limit (at most 2^22 points);
  - the environment's `table.insert` is still the C function it was at load.
  Anything else runs the Lua original.
- **Offline** (`lua_native_test.exe scp <lua dll> <pathfinder_component.lua> 60 3000`). Four worlds load the stock
  text through the hook's own `lua_load` path: stock, port, verify, probe. Each runs the same random calls:
  - points with holes, with a metatable, falsy, or a string;
  - index / limit nil, 1.5, `'3'`, NaN, negative, 0, 7.9;
  - `_sv` missing, not raw, a number, or with `__newindex`;
  - `__saved_variables` missing, or without `mark_changed`;
  - `mark_changed` that fails;
  - `table.insert` replaced by a Lua function;
  - self nil.
  After every call it compares success, error text, the returned value, the stored path (point identities, count,
  border), the `__newindex` log and the `mark_changed` count.
  **Result: PASS, 60 seeds x 3,000 calls, 0 differences, on our lua-5.1.5.dll and on the original.**
  - 102,653 native calls, 248,444 fallbacks (the test aims at edge cases);
  - verify: 51,804 compared, 0 mismatches.
  - Planted bugs: no nil skip gives 30 differences; one point for an empty range gives 28. Verify counts mismatches
    in both.
- **In game (lnverify_200, `runs\20261121_083036`, 200 save, 1x, 15 min, ln_scp=2):** 209,312 calls, all native
  (0 fallbacks), 209,312 verified, **0 mismatches**. But native 1,302 ms vs Lua 1,110 ms in total (6.2 vs 5.3 us per call,
  native first so it meets the cold caches): **no gain**. The whole function costs ~0.06 ms/tick (11.8 calls per tick, short
  remaining paths, `mark_changed` dominating), not the sampler's 0.65. **Stays off; not proposed as a default.**

## 4. Runs
### 4.1 lnverify_200 (`runs\20261121_083036`, main 1f3f9c2 + hook build 08:06, 200 save, 1x, 15 min, ln_probe=1 ln_scp=2)

| | lnverify_200 | segval_200 (main, 20261120_131834) | base game (hcprobe2_vanilla_200, 20261119_113503) |
|---|---|---|---|
| ticks/s | 19.06 | 19.10 | 12.94 |
| Lua update ms/tick | 15.03 | 15.09 | 25.62 |
| server busy ms/tick | 48.02 | 47.53 | 75.96 |
| frames > 66 ms | 3.1 % | 3.1 % | 15.9 % |
| asserts | 0 | 0 | 0 |

This run is a measurement, not a benchmark:
- the probe wraps ~1,830 calls per tick;
- the verify mode runs `set_current_path` twice.
Even so, its totals stay within run-to-run spread of main.

**Probe: exact per-call costs** (`lua_native_probe.tsv`; 17,716 ticks). "excl" = time not spent inside another probed
function. It still includes unprobed Lua callbacks (timer callbacks under `set_now`, found callbacks under
`_call_found_cb`, listeners under `trigger`) and every native call. Each probed call also carries ~0.2 us of wrapper
overhead.

| function | calls/tick | us/call excl | ms/tick excl | reading |
|---|---|---|---|---|
| time tracker `set_now` | 3.0 | 473 | 1.41 | Almost all of it is the fired timers' callbacks (the game logic they run). |
| item_search `_call_found_cb` | 22.5 | 28.7 | 0.64 | The actions' found callbacks. |
| pathfinder_component `find_path_to_entity` | 9.7 | 57.8 | 0.56 | Engine A* set-up (create / add_destination); wasted-searches chat. |
| events `listen` | 176 | 2.8 | 0.49 | Engine listener creation, mostly from AI think starts (AI chat Fix 3). |
| events `trigger` | 23.5 | 20.1 | 0.47 | The listeners it calls. |
| item_finder `find_reachable_entity_type` | 23.2 | 16.7 | 0.39 | Nearly every call creates a new search (ItemSearch `__init` 399,905 of 411,348 calls) with a new engine item finder. |
| effect_tracks `__init` (late) | 5.7 | 55.4 | 0.31 | Effect / animation set-up through the engine. |
| entities `get_world_location` | 109 | 2.35 | 0.26 | Two luabind calls. |
| ai_service `can_acquire_ai_lease` | 122 | 1.8 | 0.22 | |
| ACE mining `_add_side_facing_blocks` | 0.7 | 254 | 0.18 | Engine Region3 operations. |
| static_scenario `_reveal_around_entities` | 0.1 | 1,351 | 0.14 | Per call a 1.35 ms spike. |
| pet_lib `get_friends_nearby` | 0.12 | 1,031 | 0.12 | Per call a ~1 ms spike (every citizen, ~6 luabind calls each). |
| `set_current_path` (verify timing) | 11.8 | 5.3 (Lua) | 0.06 | See 3.1. |

- **Thin wrappers** (entities helpers, `events.listen*`, leases, filters, `currently_building`, buffs `has_buff` ...):
  1,525 calls per tick, 1.87 ms/tick, 1.2 us per call, probe overhead included. Their body is one or two luabind calls.
  An exact C version keeps those calls and saves only the Lua frame, roughly 0.05-0.1 us per call: under 0.1 ms/tick
  in all.
- **The sampler overstates Lua lines that run right after native work.**
  - `set_current_path` lines 297-298 were "the hottest Lua line" (10.3 s in segval_200); the function really takes 1.1 s.
  - The ~9 s difference is native work done before the callback. It is not `FollowPath::get_path_points` (0xE9D750),
    which stays below the top-251 inclusive cutoff (< 0.7-0.9 % of the server thread) in both older native profiles
    (20261118_032204, 20261118_222539).
  - So the sampler ranking can choose where to look, not what to port.

## 5. Verdict and next steps
- **Exact native ports of these Lua functions do not pay.** Their own Lua work is small; the cost is the engine calls
  they make. An exact port must make the same calls in the same order. `ln_scp` proves it: exact (0 mismatches in
  209,312 calls) and no faster.
- **Proposed defaults: none.**
  - `ln_scp` stays off. It is kept as the reference port for the mechanism and its test.
  - `ln_probe` stays as an off-by-default measurement tool. Unlike the sampler, it gives exact calls and time per
    function.
- **Where Lua-update time can still be cut** (other chats' areas; from the table above):
  1. luabind per-call cost: ~1,500 helper calls per tick, plus the calls inside every function above (luabind-dispatch
     chat).
  2. Item-search churn: ~23 searches created and destroyed per tick, each with a new engine item finder (AI chat).
  3. Engine A* set-up from `find_path_to_entity`: 0.56 ms/tick (wasted-searches chat).
  4. Listener creation per think start: 176 `listen` calls per tick (AI chat, Fix 3).
- **The 1 ms+ spikes** (`_reveal_around_entities`, `get_friends_nearby`) matter for frame time, not the average. An
  exact port would only cut their bytecode, since they are per-citizen luabind loops.
- **4x:** not measured with the probe. The 4x sampler ranks the same functions; a 4x probe run would only rescale the
  table. One should run before this verdict is applied to 4x.
