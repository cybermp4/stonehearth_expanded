# Server phases: physics, trace firing, real-time timers (2026-11-18)

Branch `server-phases` (worktree `C:\Dev\StonehearthPerf-phys`). Roadmap section 4, entry "2026-11-18 (user: other parts
of the engine worth decompiling)". Code: `hook\src\server_phases.h` (+ `sensor_dedup_core.h`), small wiring edits in
`hook\src\stonehearth_expanded.cpp` (feature switches, a phase marker in `hk_phase`, two lines in the native sampler, include /
install / per-minute log). Offline test `hook\test\sensor_dedup_test.cpp`. Report tool `tools\phase_stacks_report.ps1`.

**State:** analysis from the decompile + the existing profiles; fixes built and offline-tested. **On by default since
2026-11-18** (user OK after the final combined runs, main 89a765e): hook `sensor_dedup=1`, `sensor_tile_skip=1`,
`lua_noarg=1`, `pcall_reuse=1`, and `grid_trace` (stonehearth_expanded_tracefix, also baked into stonehearth.smod as
`stonehearth/stonehearth_expanded/tracefix_server.lua`). Each can still be switched off (`=0`, or
`"mods.stonehearth_expanded_tracefix.grid_trace": false`). Diagnostics (`phase_diag`, `phase_prof`) stay off.

## In short

| phase (best_200, run 20261118_040916) | ms per tick | what it really is | biggest waste found |
|---|---|---|---|
| `physics` (0x77C820) | **6.5** (max 18.7) | ~100 % **sensors**: flush of the physics tracer (= "sensor moved" handlers) + contents update of every dirty sensor | every hearthling's 64-block sight sensor re-walks ~700 nav tiles and re-scans its whole 129-block cube on **every 1-voxel step** |
| `lua_traces` (0x76EAC0) | **5.3** (max 63 in play) | flush of the Lua tracer: Lua callbacks of changed objects, ~80 % of it **entity position traces** | Lua work inside the callbacks (AI position callback: 3 luabind calls per step) |
| `timers_real` (0x793F70 on Simulation+0x1690) | **1.4** | AI coroutines woken by `sleep_realtime` - the only Lua callers are `ai_component.lua:584` (0 ms "unyielding spin" sleep) and :542 (250 ms, not in world); engine-internal timers unknown, census pending | AI threads that spin without doing work (AI chat); nothing exact in the engine |

- The **438 ms max of `lua_traces` is the first tick after loading** (iteration 2927 ms at 04:11:34, tick 2470 ms), not a
  gameplay stutter. During play the max is 63 ms; 152 iterations had > 20 ms of trace firing (bursts of ~35 ms a few
  frames apart, e.g. 04:14:12, 04:14:42, 04:15:49).
- Fixes built (exact, each with a verify mode; on by default since 2026-11-18): **`sensor_dedup`** and
  **`sensor_tile_skip`** (physics).
  Expected together roughly 2-4 ms per tick on the 200 save (estimate from the 100-save profile shares; to be measured).

## 1. Physics phase (0x77C820 "Simulation::PhysicsUpkeep")

Decompile:
```
PhysicsUpkeep(sim):
    TracerBufferedWrapper::flush(sim+0x12A8)        // the PHYSICS tracer: fires buffered native traces
    grid = 0x770CB0(sim, 0)                          // nav grid #0 (created on first use)
    0x662030(grid):                                  // dirty sensors
        list = move(grid+0x420)                      // sensors queued dirty since the last tick
        for sensor in list: 0x683C50(sensor)         // recompute the sensor's contents
```
Collision trackers and mob movement are **not** in this phase (they run synchronously when a transform changes).

Shares (100-save best-config profile, run 20261118_032204, 482k server samples; phase = 4.34 % of the server thread):

| function | % of server | % of phase |
|---|---|---|
| contents update loop `0x662030` -> `0x683C50` | 2.53 | **58** |
| ... `0x683C50` self (entity scan, de-dup, hash map) | 1.25 | 29 |
| physics tracer flush -> "sensor moved to" `0x682B40` | 1.73 | **40** |
| ... tile walk `0x683330` | 1.68 | 39 |
| ... ... tracker-map lookups `0x687C80` (leaf) | 0.70 | 16 |

So the phase is the sensors. Who has sensors: `sensor_list` in entity JSON; **every hearthling has `sight` radius 64**
(`stonehearth/mixins/base_human/base_human.json`; monsters 64, critters 16, doors 2, turrets 30-35, ...).

### 1.1 Sensor moved (0x682B40 -> 0x683330), on every voxel step

`0x682B40` (callback of the sensor entity's transform trace, in the physics tracer) recomputes the sensor's voxel bounds
(+0x3C = entity position + sensor cube). If they differ from the last bounds (+0x20) - i.e. on **every 1-voxel move** -
it calls `0x683330`:
1. for each nav tile of `tilecube(last)` not in `tilecube(new)`: erase its SensorTileTracker (map at sensor+0x98);
2. for each nav tile of `tilecube(new)` (`tilecube` = min>>4, (max+15)>>4: 16-voxel tiles): look it up in the map
   (`0x687C80`); if missing and `FindTile(grid, p)` (`0x6531B0`) finds a tile, create a SensorTileTracker;
3. if not queued yet (+0xF8 == 0): queue the sensor dirty (`0x6490D0` -> grid+0x420), +0xF8 = 1.

A 64-radius sight cube is 129 voxels wide -> 9 tiles per axis -> **~729 hash lookups per step**, but the tile cube only
changes when the bounds cross a 16-voxel tile border (about 1 step in 16 per axis). Step 3 means every step also triggers
a full contents update (1.2).

### 1.2 Sensor contents update (0x683C50), once per dirty sensor per tick

For every tile tracker of the sensor: every entry of the tile's collision-tracker list (tile+0xC8, 24 B: entity id +
weak_ptr<CollisionTracker>) -> **de-dup by entity id with a linear search over all ids seen so far** (loop 0x684060) ->
lock the tracker -> sensor filter (cube intersection) -> insert into a fresh hash map. Then diff with the old contents
(dm::Map): add new entities, remove gone ones (these Map changes fire the Lua sensor traces later, in `lua_traces`).
For a sight cube over a town the scan covers every item, plant, wall piece, hearthling ... in 9x9x9 tiles; the de-dup is
quadratic in that number.

### 1.3 Fixes (exact)

**`sensor_dedup=1`** (2 = verify): the loop head at 0x684063 jumps to a stub that asks a hash set instead of scanning.
The set is synced from the engine's own vector (so it holds exactly the ids the linear search would see; a new update
starts with an empty vector) -> the answer is identical for every test; the engine still pushes the id itself. The stub
saves r8-r11 and xmm0-5 and leaves rdx = vector size like the engine's code; no jump target lies inside the 6 patched
bytes (scanned +-8 KB). Verify mode also runs the engine's search and uses its answer, counting mismatches.
Offline test `hook\test\sensor_dedup_test.cpp`: **23.7 M random tests, 0 mismatches**; the real stub run in a harness
**4.5 M times: right exit every time, r8-r11 / xmm0-5 / rbx / r14 / r15 / rsp unchanged, rdx = size**.
Log line `sensor de-dup:` (updates, tests, ids the linear search would have scanned, max ids per update).

**`sensor_tile_skip=1`** (2 = verify): hook on `0x683330`. Steps 1+2 are skipped when
`tilecube(last) == tilecube(new) ==` the cube of this sensor's last full walk, the nav grid, its bounds (grid+0x348) and
the tracker map (groups pointer + element count) are unchanged, and **no GridTile was constructed since** (hook on the
GridTile constructor `0x678840` = epoch counter). Then step 1 erases nothing (same cube) and every tile without a tracker
still can't be found (FindTile needs a tile inside the grid bounds that is in the grid's tile map; only construction adds
one), so step 2 adds nothing. Step 3 runs as in the engine (`shared_from_this` 0x688330, `0x6490D0`, flag). Only the
server thread; skipped if the `physics.sensor_tracker` log level would print. Verify mode runs the original even when the
skip conditions hold and counts its erase / insert calls (call sites 0x6837DA / 0x6838ED patched to counters): any
call = a skip that would have been wrong. Log line `sensor tile skip:` (calls per tick, skipped, full walks by reason,
avg us skipped vs full).

Not done (larger, still exact candidates): incremental contents (only re-test entities of tiles whose tracker list
changed + the cube's border slabs) - needs the per-tile change hooks; the profile run will tell whether it is worth it.

## 2. Trace firing (`lua_traces`, 0x76EAC0)

Decompile: `76EAC0(sim)` = (debug log) + **`TracerBufferedWrapper::flush(sim+0x12B8)`** - the Lua tracer.

`TracerBufferedWrapper::flush` (0x4CBEE0), tracer layout: +0x30 allocator, +0x38 modified-object set (count at +0x50),
+0x70 destroyed-object vector, +0xA0 sparse map ObjectId -> TraceBufferedList (memory side: `docs\engine_leaks.md`):
```
do {
    swap the modified set and the destroyed vector into locals
    0x4CD580(tracer, &modified, &destroyed):           // one round
        for id in modified:  list = map[id]; 0x4FEE00(list, "changed" lambda); erase list if empty
        for id in destroyed: list = map[id]; 0x4FEE00(list, "destroyed" lambda); ...
    // 0x4FE200: for each weak_ptr<TraceBuffered> in the list: lock, call the trace's flush (vtable), swap-remove expired
} while (callbacks modified / destroyed more objects)     // cascades are fired in the same flush
```
Duplicates are already merged (one entry per object per round, a set), and a trace fires once per round; C++ overhead
per fire is a few atomic ops + 3 indirect calls (~0.1 ms per tick at thousands of fires) - not where the time goes.

Profile (100 save): `76EAC0` 5.50 % of the server thread. All buffered flushes together (both tracers) 7.4 %, of which
`BoxedTraceBuffered<Boxed<Transform>>` (0x5B46C0) 6.2 % -> after taking out the physics tracer's sensor-moved handlers
(1.7 %, also transform traces) **~4.5 of the 5.5 % = ~80 % of `lua_traces` are entity position (transform) traces that
call Lua**. Lua subscribers that fire on every step of a moving entity (vanilla unless noted):
- `stonehearth/components/ai/ai_component.lua:516` - **every AI entity** traces its own location
  (`'top frame position trace'` -> `_on_position_changed`, mostly a no-op unless a location was captured);
- `task_tracker_component.lua:148` ('cancel task if entity moves'), `entity_forms_component.lua:269` (restock),
  `mining_zone_component.lua:322`, `mount_component.lua:273`, storage traces in pickup/drop actions, traits;
- ACE: `sibling_entities_component.lua:40`, `connection_service.lua:309`, `universal_storage.lua:312`,
  `water_signal_component.lua:48`, patrol banners.
### 2.1 The callback path (round 2, 2026-11-18)

Lua `trace:on_changed(fn)` = `BoxedTraceWrapper<BoxedTrace<Boxed<Transform>>>::on_changed` (0xFD60D0) stores a
`std::function<void(const Transform&)>` (lambda e8005906..., body **0xFD1040**) on the trace. One fire:
```
0xFD1040 -> luabind call proxy 0xFC7910:
    lua_rawgeti(registry, fn ref)                      // push the Lua function
    copy the Transform, push it as a NEW luabind userdata (0x808960)
    0x10D6240 luabind pcall(L, 1, 1):
        lua_pushcclosure(error handler 0xC6A8E0)       // a NEW C closure (GC object) on EVERY C++ -> Lua call
        lua_insert; lua_pcall; lua_remove
    0x1E3060: result -> luabind::object (luaL_ref)     // ... and 0xFD1040 luaL_unref's it right away
```
Profile (100 save): `0xFD1040` = **4.37 % of the server thread** (= the 80 % above). Inside it the Lua code itself is
1.24 % (leaf 0x10D6240 <- 0xFC7910); the rest is mostly C++ called back from those Lua functions through luabind
(the `0xEFDF10` / `0xF211E0` dispatch rows): the AI callback almost always runs
`self._entity:get_component('mob'):get_world_location()` + `:distance_to()` (`_last_captured_location` is re-set at
every AI loop start, `set_entity_state_is_stale(false)`), i.e. three luabind calls and two new userdata per step.

Engine-side options (built 2026-11-18 on the user's go-ahead, on by default since the final combined runs the same day,
**"same logic, different GC timing"**:
Lua sees exactly the same calls, but fewer Lua allocations shift when GC steps and finalizers run - and in this engine
finalizer timing is gameplay-visible (a dropped pathfinder keeps working until collected), so they are not "exact" in
the strict sense of the sensor fixes):
- **`lua_noarg=1`** (2 = count only): `0x808960` does not just push the Transform - it does `operator new(0x50)` for a
  C++ copy, wraps it in a luabind userdata, and that userdata is finalized and deleted later. For Lua callbacks without
  fixed parameters and not vararg (`function() ... end`: the AI and task-tracker callbacks) the VM drops the argument
  before the first instruction anyway (luaD_precall: top = base + numparams). Patched at the two call sites in
  `0xFC7910`: 0xFC79B7 (pcall, nargs 1 -> 0 when the push was skipped; patched first, harmless alone) and 0xFC79A7 (the
  push). The Transform copy is plain data (4-qword copy), so nothing is left behind. Proto offsets (closure +0x20,
  numparams +113, is_vararg +114) are the same in the original dll and our rebuild; the first 256 Lua functions are
  checked against lua_getinfo (linedefined / lastlinedefined), a mismatch switches skipping off.
- **`pcall_reuse=1`**: one error-handler closure per Lua state (kept in the registry, checked to still be that handler
  before every use: a reloaded state can reuse the old registry address) instead of `lua_pushcclosure` on every
  C++ -> Lua call. The handler 0xC6A8E0 only reads its argument (no upvalues, no environment). Affects every luabind
  call on every thread; shares the 0x10D6240 hook with the phase_diag census.
- Offline test `hook\test\lua_cb_test.cpp`, run against **both** the game's original lua-5.1.5.dll and our rebuild:
  12 function shapes (params, vararg, upvalues, nested, C functions) -> layout + eligibility right; every eligible
  function returns the same with and without the argument; **60,000 paired pcalls** (results, string / table / runtime
  errors, nested pcall, coroutines, a second thread, two handlers, no handler, 2 state reloads incl. one at the same
  address = stale ref path) through the engine's algorithm and through pcall_reuse: identical return codes, stacks and
  handler calls. Timings in isolation: engine pcall 57-62 ns -> 27-28 ns with reuse; a 0x50-byte userdata argument
  costs ~65 ns per call before luabind's C++ new + holder + finalizer.
- **Error-path review after the jb8_100 crash (2026-11-18)** (run 20261118_184605: AI CHECK cascade, then "lua panic.
  forcing application exit" + "error string missing at top of stack in PCallCallbackFn"). The engine's 0x10D6240 has no
  exception handler (.pdata unwind flags 0: no try/catch, no C++ cleanup); its 146 bytes are: handler = 0x57077(),
  base = gettop - nargs, pushcclosure, insert(base), pcall(nargs, nres, base), remove(base) if base - exactly the steps
  of `lc_pcall_reuse`, so a C++ exception unwinds through both alike. The handler 0xC6A8E0 ("PCallCallbackFn", 1607
  bytes) uses no registry / environ / globals / upvalue pseudo-index, so one shared closure behaves like a new one per
  call. The two log lines come from the engine's panic function 0xC6B0C0: it logs the panic, calls 0xC6A8E0 to print the
  (non-string) error object, and exits - i.e. a Lua error raised outside any protected call, not in 0x10D6240.
  Offline section F of `lua_cb_test.cpp`: 108 error-path cases (string / nil / table / false / runtime errors, a failing
  handler, no handler, nested pcalls with inner errors caught or rethrown, a C++ exception thrown inside the protected
  call; nres 0 / 1 / multret; each on a fresh state, plus a follow-up call on the same state) give identical results
  for the engine's algorithm and pcall_reuse on both lua dlls. Side finding: a C++ exception inside a protected call
  escapes lua_pcall in both dlls (C build, longjmp) and leaves the state's call info unrestored - engine and reuse alike.
  Remaining difference: GC timing (one closure allocation fewer per luabind call), as for lua_noarg.
- Expected size (estimate): pcall_reuse ~30 ns x all luabind calls per tick (census `#all` gives the count), lua_noarg
  ~0.2-0.3 us x position callbacks to 0-parameter functions; plus less Lua garbage for the GC. Probably 0.3-1 ms per
  tick together; to be measured.
- Not built: dropping the result ref / unref pair (luaL_ref + luaL_unref per callback): exact, but ~0.1-0.2 us per call.
The real lever is Lua-side (AI chat): fewer position subscribers or cheaper callbacks.

The census in `phase_diag` (section 4) counts every Lua callback inside these phases by source line, with its
parameter count, so the next run gives calls per tick and cost per callback.

### 2.2 Who subscribes to positions (Lua review, round 3, 2026-11-18)

Source: vanilla `stonehearth.smod` + `radiant.smod` and ACE `stonehearth_ace.smod` (workshop 1577375188), Lua only,
extracted read-only to the scratchpad. Walking: the C++ `FollowPath` (`use_cpp_follow_path` defaults to true) moves the
mob by `speed * base_walk_speed` **every game loop**, to fractional positions, so a walking entity's transform trace
fires on every loop, not once per block.

**Two kinds of position trace:**
- `radiant.entities.trace_location` = plain `mob:trace_transform`: the subscriber's Lua function runs on every move.
- `radiant.entities.trace_grid_location` (`radiant/modules/entities.lua:1315`) = a `FilteredTrace`
  (`radiant/modules/filtered_trace.lua`): the engine calls the wrapper `function(...)` on **every move**; it builds a
  table `{ filter_fn(...) }`, the filter calls `mob:get_world_grid_location()` (a luabind call returning a new Point3)
  and compares it with the last one (luabind `__eq`); only on a new block does it call the subscriber. Because the
  wrapper is **vararg**, `lua_noarg` cannot skip the Transform copy for it.

**On every walking hearthling, every game loop** (the steady load):

| subscriber | kind | who has it | work when it passes |
|---|---|---|---|
| `ai_component.lua:516` | plain | every AI entity | AI chat (`ai_position_check`); lua_noarg-eligible |
| `swimming_service.lua:55` | grid | every entity with free will | per block: `get_entities_in_cube` (1x3x1) + water check |
| `appeal_component.lua:109` | grid | citizens (appeal) | per block: distance check; samples the area once it moved far enough |
| ACE `ace_check_stuck_when_idle_action.lua:15` | grid | every AI that has thought about idling once (kept until the action is destroyed) | per block: resets a cooldown |
| ACE `find_target_observer.lua:481` | grid | entities with the find-target observer (whole activation) | per block: returns early unless it has a target and moved far enough |

So a walking hearthling costs about **1 plain + 3-4 grid-filter Lua calls per game loop**, and most grid-filter calls do
nothing (no block change). Situational, same pattern: `follow_path_action` / ACE `ace_follow_path_action.lua:141`
(only with `grid_location_changed_cb`), `chase_entity`, `walk_in_formation*`, combat target checks, siege, raiders
(`raid_timeout_observer`, plain).

**Rarely fire** (the traced entity seldom moves): `task_tracker_component.lua:148` (items; cancels once),
`entity_forms` restock, `mining_zone`, `mount` (user sitting), storage traces in pickup / drop actions (the storage
entity), `animal_companion` (only before the hearthling is placed), ACE `sibling_entities`, `connection_service`,
`universal_storage`, `water_signal`, patrol banners, `build_undo_manager`. Not worth fixes unless the census says
otherwise.

**Candidate fixes for what is left after `lua_noarg` / `pcall_reuse`** (1 and 2 built 2026-11-18, see below):
1. **Census upgrade (diag only, built):** before, every grid trace was counted as one row,
   `filtered_trace.lua:7`. Resolve the real subscriber (wrapper upvalue `self` -> `_changed_cb` -> source line) and
   count block changes vs no-ops (the filter's `last_location` upvalue is replaced only when the block changed). This
   sizes 2 and 3.
2. **`grid_trace` (Lua, same decisions, fewer allocations = GC-timing class; built: `mods\stonehearth_expanded_tracefix`, on by
   default since 2026-11-18, off with `mods.stonehearth_expanded_tracefix.grid_trace = false`):** a replacement
   `trace_grid_location` with the same object API (`on_changed`, `on_destroyed`, `push_object_state`, `destroy`) whose
   engine-called function takes **no parameters** (so `lua_noarg` drops the Transform copy + userdata) and builds no
   table / `unpack`. Same filter, same nil handling (nil vs Point3 compares false without `__eq`), `last_location` still
   only updated while a callback is set, one engine trace per subscriber as before (same notification order).
   Cost left per call: the C++ -> Lua call, `get_world_grid_location`, `__eq`. Offline-testable with `tools\luarun`.
3. **Native grid pre-filter (engine, bigger):** skip the Lua call when the entity's block did not change. Needs
   `Mob::GetWorldGridLocation` (rounding, parent chain) reproduced natively and the last block kept where the hook can
   read it (numbers, not a Point3). Only if 1 shows that no-op filter calls are a large share.
4. Rejected: one shared engine trace per entity for all its grid subscribers - fewer calls, but the engine fires a
   trace list in its own order (with swap-remove on destroy), so notification order would change.
5. Not position traces: the other ~20 % of `lua_traces` are sensor / component traces (e.g. sight sensor contents ->
   `find_target_observer`); the census ranks them too.

**Built (2026-11-18):**
- `mods\stonehearth_expanded_tracefix\stonehearth_expanded_tracefix_server.lua`, fix `grid_trace` (on unless `"mods.stonehearth_expanded_tracefix.grid_trace":
  false`; the same file ships baked into stonehearth.smod as `stonehearth/stonehearth_expanded/tracefix_server.lua`, and an "already
  loaded" guard makes the second copy do nothing; stands down if AOC is installed. **In-game finding 2026-11-18:** the
  first version looked the class up with `debug.getupvalue`, which the game's Lua sandbox removes
  (`radiant/lib/check_sandbox.lua`), so it stood down with "FilteredTrace is not the stock one" in every final combined
  run (20261118_123634, _125708, _131447) and in the bake check (_164044): **the final numbers do not include
  grid_trace**. Fixed: the class is taken from an object the stock function builds when called once on plain Lua
  stand-ins (which also checks the stock call sequence), the span checks are unchanged, and a failing check now logs
  the method with its source and lines. Both offline tests now run under the game's sandbox and fail on the old version.
  It also stands down if `trace_grid_location` / `FilteredTrace` are not the stock spans.) **When it applies:** right
  when its file is loaded (baked: required at the end of `stonehearth_server.lua`'s top-level code, after
  `radiant.entities` exists and before stonehearth's `radiant:init` handler creates the services). The play-test build
  (main 06d93f0) applied it at `radiant:required_loaded` and logged "late": that event comes after the services, so the
  swimming service's grid traces and the others made at load kept the stock wrapper. AOC is checked at load through
  the engine's mod list (name or manifest namespace `aoc`); AOC listed or the list unreadable -> it applies at
  `radiant:required_loaded` as before, and if the global `aoc` appears there without having been listed, the stock
  function is put back. It builds the same FilteredTrace object (stock class and methods) and
  registers a wrapper without parameters: same engine calls in the same order, same filter, same callback calls with
  the same single argument, one engine trace per subscriber (notification order unchanged). Only Lua allocations
  change (no table per call; with `lua_noarg=1` no Transform copy + userdata per call) and an error inside a
  subscriber shows this wrapper in its traceback. `tools\bench_run.ps1 -Vanilla` parks the mod.
- Offline test `tools\luarun\tests\grid_trace_test.lua` (stock commons.lua / filtered_trace.lua / entities.lua loaded at
  their real lines): stock vs patched on the same random sequence (traces created / destroyed, callbacks set / replaced
  / cleared, steps within and across blocks, teleports, leaving the world, push_object_state, fires with and without the
  Transform argument): identical engine calls, callback calls + arguments, objects. Three deliberately wrong variants
  (update without callback, extra argument, callback with nil) are each caught.
- Census probe: `lua_cb_core.h` `lc_grid_probe` / `lc_grid_after`, used by `phase_diag`; test section E of
  `hook\test\lua_cb_test.cpp` fires both wrappers through the engine's pcall algorithm with the probe around it.

## 3. Real-time timers (`timers_real`, 0x793F70 with this = Simulation+0x1690)

`TimeTracker::Advance(tracker, now)` (same function for the game-time tracker, 0.05 ms/tick, and the real-time one at
Simulation+0x1690):
records 0x50 B at +0x10 (+0x38 std::function, +0x40 due time, +0x48 active), index vector +0xA860 sorted by due time
**descending** (pop from the back), free list +0xA038, new-timer list +0xB088.
```
if (new timers were added) std::sort(index vector, due(a) > due(b))     // 0x7932E0 introsort, NO tie-break
while back is due: if active: call + destroy the std::function; free the slot (0x793730)
append the timers created during the callbacks; mark "needs sort"
```
Cost: the callbacks plus a full sort whenever a timer was added. **No exact optimization**: timers with the same due
time fire in the order std::sort leaves them in; a heap or a merge would change that order.

**What the callbacks are (round 2):** Lua's own realtime timers (`radiant.set_realtime_timer` etc.) live in a Lua
`time_tracker` driven from `radiant.on_game_loop` (lua_update phase), not here. The native real-time tracker is used by
**`LuaThread::sleep_realtime` (0xF922A0)**: it arms a timer whose lambda (0xF968D0) resumes the AI coroutine. Callers:
`ai_component.lua:542` (250 ms while the entity is not in the world) and **`ai_component.lua:584`: `sleep_realtime(0)`
whenever an AI loop "thought or aborted without yielding"** (the unyielding-spin guard; after
`WAIT_AFTER_UNYIELDING_MS` it backs off with a game-time timer and shows "confused"). So `timers_real` = AI threads that
spin without doing real work, resumed one frame later to run their AI loop again - AI work (AI chat), not engine
overhead. `phase_diag` now counts wakes and their time per AI thread (name = `tostring(entity)`, digits grouped) and
the 0 ms / other sleeps -> `lua_callbacks.tsv` rows `ai_thread`.

## 4. Diagnostics built (for the first game run)

- **`phase_prof=1`** with `native_prof=2`: the native sampler tags every server-thread sample with the phase it is in
  (`g_phaseNow`, set in `hk_phase`) and keeps collapsed stacks from the phase function down for physics / lua_traces /
  timers_real / timers_game -> `phase_stacks.tsv`; `tools\phase_stacks_report.ps1 -RunDir <run>` prints per phase the
  inclusive / self shares (also as ms per tick from `summary.txt`) and a top-down tree.
- **`phase_diag=1`**: per minute in hook.log: sensor contents updates per tick + avg / max time; trace flushes per
  tracer (physics / Lua / other) with rounds per flush (cascades), objects modified / destroyed per flush, time; real-time
  timer census (active, pending, free; callback std::function vtables by count).
  Plus `lua_callbacks.tsv` (every minute): `callback` rows = each Lua function called from C++ (luabind pcall 0x10D6240)
  inside physics / lua_traces / timers, by `source:line`, with calls per tick, ms per tick, avg / max, args passed per
  call and the function's parameter count (0 params + 1 arg = the Transform conversion was wasted); `ai_thread` rows =
  sleep_realtime wakes per AI thread name with time and 0 ms / other sleeps; `#all` = all luabind pcalls on the server
  thread per tick (sizes the error-handler-closure allocation). Hooks: 0x10D6240, 0xF968D0, 0xF922A0 (only with
  phase_diag=1; ~2 lock ops per callback while it is on).
  Grid traces (section 2.2): calls of the shared wrapper (`filtered_trace.lua:7`, or the grid_trace wrapper) are counted
  under the real subscriber, named `<source:line> [via filtered_trace]` / `[via grid_trace]`, and the last column
  `block_changes` counts the calls in which the entity's grid location changed (the filter's `last_location` upvalue
  was replaced; `lc_grid_probe` / `lc_grid_after` in `lua_cb_core.h`, public Lua API + a registry pin per call, diag
  only). calls minus block_changes = calls that did nothing (what a native pre-filter could skip).
  Sensor dirty census (added 2026-11-18, section 6.4): why each sensor contents update ran, the tile notifications behind
  it, its Map adds / removes, and a sampled tile census -> two `sensor dirty census:` lines per minute in hook.log.

## 5. Run plan (when game tests are un-paused)

1. Diagnostic run, 200 save, 15 min hands-off, best config + `phase_prof=1, native_prof=2, phase_diag=1` -> shares per
   phase from real stacks, sensor and trace counts. (Sampler cost: same as earlier native_prof runs.)
2. Verify run, 200 save: `sensor_dedup=2, sensor_tile_skip=2` (+ `phase_diag=1`): expect 0 mismatches in both log lines.
3. "On" run, 200 save: best config + `sensor_dedup=1, sensor_tile_skip=1` vs `best_200` (+ base-game column from
   `base_200`), physics ms per tick and t/s.
4. GC-timing options: a run with `lua_noarg=2` (count only) + `phase_diag=1` sizes them; then an "on" run with
   `lua_noarg=1, pcall_reuse=1` (watch hook.log `pcall_reuse` / `lua_noarg` lines: no "LAYOUT MISMATCH", no stale-ref
   storm), lua_traces ms per tick and t/s vs the sensor-fix run.
5. grid_trace (section 2.2; on by default since 2026-11-18, with `lua_noarg=1`, whose point here is that the wrapper
   then gets no Transform). stonehearth.log must show `stonehearth_expanded_tracefix: grid_trace: applied at load (before the
   stonehearth services)` and `... patched code is running`; with `phase_diag=1` the grid rows read `[via grid_trace]`, none
   `[via filtered_trace]` (the census recognises both the dev mod file and the baked `stonehearth/stonehearth_expanded/
   tracefix_server.lua` by the tail `tracefix_server.lua`). No separate verify run: the offline tests cover the
   decisions; the diag run shows it active. Their `block_changes` column sizes the native pre-filter (2.2, item 3).

## 6. Sensors after the two fixes: what is left, next exact cuts, worker-thread proposal (2026-11-18, offline)

Asked by the user: `update_sensors` shows in the perf bar again; "did we ever move the sensors into multithread?" - no.
Sources: jb8_200 (20261118_164606, both fixes on) per-minute deltas of the hook.log counters (17:00-17:02, 18.93 t/s);
the two 100-save runs with `phase_diag=1` (comb_check_100 20261118_111946, airp_check_100 20261118_115214; both fixes
in verify mode = 2, so a bit slower than "on"); decompile. No new profile since the fixes (no `phase_prof` run yet).

### 6.1 Where the ~4.6 ms per tick go (200 save)

| part | 200 save (jb8_200) | 100 save (diag runs) |
|---|---|---|
| physics phase | 4.56 ms/tick | 3.05-3.19 (verify) / 2.1-2.2 ("on" runs) |
| sensor moved -> tile walk (physics tracer flush) | 24 moves/tick: 22 skipped x 0.3 us + 2.1 full walks x 80 us = **0.18 ms** | 35/tick, all full in verify mode: 1.2 ms |
| rest of the physics tracer flush | ~0.1-0.2 ms [ESTIMATE] | ~0.1 ms |
| **contents updates `0x662030` -> `0x683C50`** | **~226 per tick x ~18.5 us = ~4.2 ms** (count measured, time = phase minus the rows above) | 136 per tick x 14.1 us = 1.92 ms (measured) |
| tracker-list entries tested per update | 82 | 37 |

**Why so many updates:** a sensor is re-scanned once per tick when it is queued dirty, and there are two reasons to queue
it: (a) it moved a voxel (24 per tick), (b) **anything changed in any of its tiles**. Every SensorTileTracker registers
a callback on its NavGridTile (`0x67CEB0`; lambda `be82ed08...` body `0x699810` -> `0x682990` -> queue `0x6490D0`), and
the tile fires it on every tracker change in that tile (`0x67DB90` from add `0x679140` / `0x679D30`, remove `0x67C7A0` /
`0x67D070`; the notification carries {entity id, kind, tracker}). The callback ignores the notification and queues
the whole sensor. A 64-radius sight cube spans 9x9x9 tiles, so one walking hearthling dirties every sensor around it:
**~200 of the 226 updates per tick are for sensors that did not move**, and each one re-walks all of its tile trackers
(up to 729) and re-tests ~82 entries to find that, almost always, nothing changed.

**One update (decompile of `0x683C50`):** lock the sensor's entity; build the sensor cube; walk the sensor's
tile-tracker map (per tracker: tracker -> tile -> the tile's first tracker list at tile+0xC8, sorted by entity id,
24-byte entries {id, weak_ptr}); per entry: id de-dup (hash set since `sensor_dedup`), weak_ptr lock (atomic), the
filter std::function at sensor+0x18 (`0x654C90` -> `0x64FA00`: finds in the NavGrid's per-entity map grid+0x1E8, then a
cube test per region piece), insert into a local hash map; then the diff: a Map find per result, a hash find per Map
entry; `dm_map_adding_44b110` / `dm_map_removing_4869e0` only for real changes. Split [ESTIMATE from the pre-fix
100-save profile: `0x683C50` self 1.25 % of 2.52 % inclusive, the linear de-dup a small part of self at 37 entries]:
tile walk ~40 %, entries (lock + filter + insert) ~45 %, diff ~15 %. The real split needs the diagnostic run in 6.4.

### 6.2 Further exact cuts (not built)

All three use the same new hook on the tile callback `0x699810` (it receives the notification in rdx) and the checks
that `sensor_tile_skip` already makes (sensor cube, tile-tracker map and grid unchanged, no new GridTile).
1. **Relevance filter** (small, simplest): the sensor only reads the tile's first list (+0xC8). Notifications that only
   concern the other two lists (+0xE0, +0xF8; add kinds 0x20 / 0x80 seen in `0x679D30`, the remove kinds in `0x67D990`
   still to check) cannot change its contents, so a still sensor that got only those need not be queued. Probably
   small: a change of a first-list entity also fires the tile-level kinds (2 = added, 1 = removed), which do count.
   Size: needs the notification kinds per update (6.4).
2. **Non-empty tile index** (exact for every update, moving or not): keep per sensor the tracked tiles whose first
   list is non-empty, kept up to date from the same notifications (list 1 gets its first entry / loses its last), in
   the order of the tracker map, rebuilt whenever the tracker map changes. The update then visits only those tiles
   instead of up to 729. Saves most of the tile-walk share: **~1.5 ms/tick on the 200 save** [ESTIMATE].
3. **Incremental update for still sensors** (largest, most conditions): record the entity ids of the notifications
   per sensor; when the sensor did not move, re-test only those ids (their tiles from grid+0x1E8 intersected with the
   sensor's tracked tiles; binary search in the sorted list; lock; filter) and diff only them. Saves the walk and the
   unchanged entries of ~200 updates per tick: **~1.5-3 ms/tick on the 200 save**, depending on how many distinct ids
   change per update (unknown, 6.4). Conditions to prove before building: every change that can flip an entry's filter
   result notifies a tracked tile with that entity's id; nothing but `0x683C50` edits sensor contents Maps; at most one
   first-list tracker per entity id (so the engine's first-occurrence de-dup cannot pick a different tracker); adds in
   the engine's order (below).
- All three keep the engine's calls and order: same `dm_map_adding` / `dm_map_removing` calls in the same order. The
  engine adds in the iteration order of its local hash map: buckets of `id mod B` ascending, newest insert first in a
  bucket (B = a prime from its table at 0x1B8F070 for 0x41 entries; max load factor 10000.0, so it never rehashes at
  these sizes); removes in Map order. Verify mode (= 2) for each: run the original `0x683C50` and compare the predicted
  add / remove sequence with the one the engine makes (hooked calls), as in `sensor_dedup=2`.

### 6.3 Worker-thread proposal (with the MT chat's survey; not built, needs the user's OK)

The MT survey (`multithreading_design.md`, "What else could run on other cores") names the sensor contents update as
the one good native candidate. Proposal, switch `sensor_mt=0|1|2` (off by default, 2 = verify) + worker count:
- **Where:** a hook on `0x662030(grid)` (the dirty-sensor loop in PhysicsUpkeep, once per tick, server thread). The
  tile walk in the physics tracer flush stays as it is (0.18 ms/tick after `sensor_tile_skip`, not worth it).
- **Phase A, off the server thread (read only):** the server thread and N workers split the dirty list (fork-join: the
  server thread scans too and does nothing else, so the world is frozen while they read). Per sensor: lock the entity,
  walk the tile trackers, scan the lists, de-dup, lock each entry, call the engine's filter, then diff against the
  sensor's Map (read only) -> the add list in the engine's add order and the remove list in Map order. Results hold ids
  and pointers to the list entries, no shared_ptr, so nothing can be destroyed on a worker. Most sensors end with an
  empty diff.
- **Phase B, on the server thread, serial, in list order (everything with side effects):** per sensor what the engine
  does around the scan: clear the queued flag (+0xF8), the perfmon counter swap (Simulation+0x1438, +0x50), and the
  `dm_map_adding` / `dm_map_removing` calls with the values copied from the list entries - same calls, same order, so
  the dm tracers and the Lua sensor traces (fired later in `lua_traces`) see the same sequence.
- **Exactness guard:** a "world epoch" bumped by hooks on everything the scan reads: the tile notifier `0x67DB90`
  (tracker added / removed / moved, list changes, tracker destruction), the GridTile constructor `0x678840` and the
  tile-tracker map changes in `0x683330` (both hooked already). If the epoch moves during phase B (a synchronous
  callback of a Map change moved, made or destroyed something), every remaining sensor runs the original `0x683C50`,
  one by one - the engine's own result at that point. The original path also runs when the `physics.sensor_tracker`
  log level would print (the engine logs inside the scan), when a sensor's entity is gone in phase B, off the server
  thread, and for short lists (< ~16 sensors, not worth the hand-off).
- **Verify (= 2):** apply through the original `0x683C50` and compare its add / remove calls with phase A's prediction.
- **Expected gain [ESTIMATE]:** 200 save: of ~4.2 ms/tick, the serial part (phase B + fork / join) ~0.2-0.5 ms; with 3
  workers + the server thread ~1.2-1.6 ms left -> **~2.5-3 ms/tick less server time**, for ~4-5 ms/tick of other
  cores' time (atomic ref-count traffic makes per-entry work slower on workers). 100 save: ~1.2-1.4 of ~1.8 ms.
  **As the MT survey found, on the 200 save the job phase is deadline-bound**, so saved tick time becomes pathfinding
  time unless `job_budget_trim_ms` grows by the same amount (e.g. 8 -> 10-11); on the 100 save (near the 20 t/s cap)
  it mostly becomes idle time. The same holds for the single-thread cuts in 6.2.
- **Risks:** (1) a hidden write in the read path (a lazy cache in the filter or the Map find): `0x654C90` / `0x64FA00`
  read only (finds + a cube test); the dm::Map find / iterate functions (`0x4B5A60`, `0x4AE0E0`, `0x4DB550`) need the same
  check before building. (2) Contended atomics on shared ref counts: speed, not correctness. (3) Synchronous side
  effects in phase B: the epoch fallback. (4) Cores: the render and UI threads and, if on, the A* workers compete; the
  A* pool could host these tasks. (5) A re-implementation of the scan and diff (~250 lines) and the add-order rule; the
  verify mode checks both on real saves.
- **Recommendation:** 6.2 first (2, then 3 if 6.4 shows few changed ids per update): it removes most of the same work
  on one core, with no new threads. What is left (moving sensors + the changed ids) is then ~0.5-1 ms/tick, too little
  to thread. Threading the full scan is the fallback if 6.2's conditions do not hold.
- **MT chat's input (2026-11-18, shared note `sensor_thread_input.md`):** same split (scan off-thread, fork-join inside
  PhysicsUpkeep, never overlapped with another phase; tile walk serial; Map diffs serial in list order). Their numbers
  (pathprobe_200, partly whole-run averages that include loading): ~245 updates per tick at ~16 us, tile walk ~0.5 ms.
  - Their preferred variant: **ordered commit** - run the engine's own `0x683C50` on the workers and make each wait
    for its turn (ticket = list index) where the scan ends and the diff starts. There is a patchable boundary: the
    diff begins with the call at **0x684A2C** (thunk 0x378D0 -> 0xAC22E0, "entity + 0x50" = the contents Map). It
    re-implements nothing, but the dm::Map writes then run on worker threads (in order): thread-affine engine state
    (TLS, thread checks in the store, pool allocators) must be ruled out first; the prologue's atomic swap of the
    perfmon counter (Simulation+0x1438, +0x50) on several threads at once would also need neutralising.
  - Their checks list adds: the hash map nodes allocated on workers and freed on the server thread (CRT heap,
    thread-safe), SEH faults on a worker -> serial fallback. The `sensor_dedup` set is already `thread_local`.
  - **Their gain estimate is lower: ~0 ticks/s in normal frames.** The time saved becomes A* time, and a larger
    trim cannot bank it: frames already idle 2.2-5.7 ms per tick at trim 8, and trim 12 bought nothing over 8. Only the
    spike frames gain: **+0.2-0.5 % ticks/s, below run-to-run noise**. Their recommendation: not worth building for
    ticks/s; incremental contents (single thread, exact) has the same ceiling at less risk.
  - So the value of any sensor work (6.2 or 6.3) is headroom for bigger towns, shorter spike frames and ~2.5 ms/tick
    more pathfinding time on the 200 save, not average ticks/s on these saves.

### 6.4 Measuring needed (runs go through the coordinator)
- One diagnostic run, 200 save, 15 min, both fixes on + `phase_prof=1, native_prof=2, phase_diag=1`
  (`tools\phase_stacks_report.ps1`) -> the real split of one update (tile walk / entries / diff).
- **Built 2026-11-18 (coordinator OK): the sensor dirty census in `phase_diag=1`** (`sc_*` in `server_phases.h`). It
  hooks the tile callback `0x699810` and patches the two Map calls inside `0x683C50` (0x684E46 add, 0x6859D5 remove) to
  counters. Two hook.log lines per minute, `sensor dirty census:`:
  - Updates by why they ran (moved / still+notified / still, no notification / first seen), each with us avg, adds,
    removes and updates with a change.
  - Notifications received (and how many while already queued), with a histogram of kinds.
  - Per still+notified update: notifications and distinct entity ids, and how many had only kinds 20 / 40 / 80 / 100
    (6.2-1).
  - Tile census on 1 update in 8: tracked tiles, tiles whose first list is non-empty (6.2-2), entries.
  Diagnostic only: the engine runs unchanged. The census walk repeats the engine's tile reads for 1 update in 8 (under
  SEH), so the physics time of a census run is a little higher than an "on" run's.
- **Sizing run done: sensors_size_200 (20261118_225351)**, 200 save, 15 min, both fixes on + `phase_prof=1, native_prof=2,
  phase_diag=1`, branch at bcb4e48 (main ffaf1bd). 18.98 t/s, physics 5.27 ms/tick (with sampler + census), 0 AI CHECKs.
  2 script errors from a mod: the `cy_pet_expansion` alligator has no `sit_on_ground` effect.
  - Overlaps: the coordinator's OpenSSL build (single thread, below normal) ran 23:00-23:10, inside the measure window
    (~22:56-23:11).
  - **Split of the physics phase** (`phase_stacks_report`, 5.34 ms/tick sampled):

    | part | ms/tick | share of physics |
    |---|---|---|
    | contents update `0x683C50` (inclusive) | 4.52 | 85 % |
    | ... self: tile walk + entry loop + inline hash map | 1.92 | 36 % |
    | ... filter `0x654C90` -> `0x64FA00` | 1.14 | 21 % |
    | ... Map diff: find `0x4B5A60` 0.52, end / iterate / deref / size ~0.55 | ~1.07 | ~20 % |
    | ... local hash map free / `operator new` | ~0.2 | ~4 % |
    | ... weak_ptr lock `0x261450` | 0.09 | 2 % |
    | physics tracer flush (tile walk `0x683330` 0.31) | 0.44 | 8 % |

    Close to the 6.1 estimate (walk ~40 / entries ~45 / diff ~15), but the diff is bigger and the entries smaller.
    `0x662030` self 0.26 ms is mostly the census hook itself (hook frames are attributed to the caller).
  - **Census** (cumulative, 4.19 M updates):
    - Why updates ran: still + notified 85 % (3.54 M), moved 15 % (0.64 M), still without a notification 0.
    - With an add or remove: 7.3 % of still updates, 34 % of moved ones. **About 88 % of all updates change nothing.**
    - Notifications: 59.5 M, 93 % while the sensor is already queued. By kind: 4 ("tracker already in the tile", i.e. a
      move inside the tile) 66 %; 1, 2, 8, 0x10, 0x20, 0x40, 0x80, 0x100 ~4-5 % each.
    - A still update got 13.5 notifications for **8.2 distinct entities** on average (6 % had more than 24).
    - **0 updates had only list-2 / list-3 kinds**, so cut 1 (relevance filter) would do nothing.
    - Tiles: 395 tracked per sensor on average (max 593), only **22.9 with a non-empty first list** (max 68), 70.8
      entries.
  - Consequence: the build order stays (b) then (c). (b) removes the diff, the hash map and the tracker hops for the 88 %
    of updates that change nothing. (c) also removes the lock + filter of every entry except the ~8 notified entities.

### 6.5 `sensor_nochange` (cut 2, built 2026-11-18 on the user's "Yes, build them"; off by default, 2 = verify)
Built differently from the 6.2 sketch: **no per-tile index of non-empty lists, and no own diff.** Before the original
`0x683C50` runs, the hook re-scans with the engine's own steps and calls (same walk order, de-dup by id **before** the
lock, `weak_ptr` lock `0x261450`, a copied `shared_ptr` handed to the filter `0x654C90`, which releases it; cube from
`0x34EB00`). It walks a cached list of the sensor's tiles instead of hopping through each SensorTileTracker. Then it
compares the passing ids with the contents Map: count == Sensor+0xB8 (as `Sensor::num_contents` reads it), and every id
passes `0x467FA0` (`Sensor::contains_contents`).
- **Equal:** it does what the original does when nothing changes: clears the queued flag +0xF8, and sets and restores
  the perfmon counter like its prologue. The original is skipped.
- **Different:** the original runs and makes the changes itself (the re-scan was wasted).

What the original does on a no-change update has no other effect: the locks and filter copies are released, and its
local hash map and the Map diff write nothing.

- **Tile cache:** the NavGridTile pointers of the sensor's tile-tracker map, in map order. `tracker+0x48` is set once,
  in the tracker constructor `0x699220`. Only `0x683330` erases or inserts trackers (`0x6837DA` / `0x6838ED`, the only
  callers of `0x687A00` / `0x680580`). So the cache is dropped whenever the original walk runs (in `hk_sensor_tiles`,
  so `sensor_tile_skip` must be on) and in the SensorTracker destructor `0x681380` (only called by the deleting
  destructor `0x6816B0`). It is also checked against the map's groups pointer, end and element count before each use.
  Memory: 8 bytes per tracked tile, ~3-4 MB on the 200 save.
- **Falls back to the original:** off the server thread, sensor entity gone, `physics.sensor_tracker` log level >= 5
  (the engine logs per entry), map unreadable.
- **Verify (= 2):** the original always runs after the decision. A mismatch is a "no change" decision followed by a
  Map add or remove, or a re-scan whose ids differ from the Map the original leaves. Log line `sensor nochange`.
- **Offline test** `hook\test\sensor_nochange_test.cpp` (core in `hook\src\sensor_nochange_core.h`): random worlds
  laid out like the engine's memory against a model of `0x683C50`. Covers tile order, refused bad layouts, the scan's
  ids and order (including entities whose entries in different tiles point at different trackers, and dead trackers),
  the no-change decision for equal / +1 / -1 / swapped / size-only Maps, balanced use counts, a cache kept through list
  / liveness / filter / Map changes, a stale cache after a hidden tracker-map change (why the hook drops it), and QcSet.

### 6.6 `sensor_incr` (cut 3, built 2026-11-18; off by default, needs `sensor_nochange`, 2 = verify)
For a sensor that did not move since its last update (same cube, grid and tile cache), only the first occurrences of
the entities named in its tiles' change notifications are re-tested (lock + filter, compared with the Map's
membership). The census gives 8.2 such entities per still update, out of ~71 entries.

Every other first occurrence can only have changed its liveness, so it is checked with a plain load of the use count
(what `lock()`'s `_Incref_nz` tests): dead and in the Map -> changed. Notified ids with no entry left must not be in the
Map. "No change" -> skip as in 6.5; otherwise the original runs.

The notifications come from the tile callback hook (`0x699810`, shared with the census). They are collected per sensor
from one update to the next, including those made during an update. Usable only while the record is **valid**: right
after an update that went through the hook or the original, the Map holds the engine's result.

**Conditions, from the decompile:**
1. **Every change of a first-list entry notifies its tile with the entity id.** Insert: `0x679D30`, kind 8 / 0x20 / 0x80
   with the id. Remove: `0x67D990`, kind 0x10 / 0x40 / 0x100 with the id, the only list-removal path (called by
   `0x67C7A0` and `0x67D070`, both of which also fire kind 1 with the id).
2. **Every change that can flip a filter result notifies every tile the tracker is in.** The filter tests the
   tracker's region against the sensor cube. A region or position change goes through
   `navgrid_collision_tracker_bounds_658f90`, called by `RegionTracker::vfunc_5` (unconditionally, on every region
   change), `MobTracker`, `TerrainTileTracker` and `0x69B0B0`. It removes the tracker from tiles of the old tile cube
   only (notify), and calls `add_collision_tracker` on **every** tile of the new tile cube (notify, also when the
   tracker is already there). Tile dirty-marking (`0x67C3D0`) is only called from those notifying paths.
   - A tracker in no tile the sensor tracks cannot reach the sensor cube through a tracked tile's list.
   - Every notification kind carries the entity id. The "already present" one is built at 0x679855 as
     `{edi, 4, tracker}`. `edi` is the id the function looks the tile's tracker list up by (0x679818) and also puts
     in the kind-2 notification for a new tracker (0x6798EA). The others are given above. So re-testing the named
     entities is enough. A first version re-tested whole notified tiles; the offline test shows id-only gives the
     same answers when the ids are right.
3. **Liveness is not taken from notifications.** A list entry keeps the first tracker's `weak_ptr` while another
   tracker of the same entity stays in the tile (`0x67D990` returns early), so that weak_ptr can expire without its
   tile hearing of it. Hence the plain load per entry.
4. **Map writes outside `0x683C50`.** The only other callers of the Map's add / remove (`0x44B110` / `0x4869E0`) are the
   Map load (`Map<int,weak_ptr<Entity>>::vfunc_2`, `0x480EB0`), the clear `0x4628A0` (its only caller is
   `Sensor::vfunc_8`) and the entity container (other Maps). Sensor has no Lua setter for its contents. Load and clear
   are hooked: on the server thread they bump an epoch that invalidates every record.
5. **Tile cache and cube:** as in 6.5, plus the cube (+0x3C) and grid (+0x18) compared with the last update's.

The verify mode checks every "no change" answer against the full re-scan (a disagreement is counted and the full
answer used). The offline test (section 7) sends the engine's notifications for random list inserts / removes and
tracker region changes (none for deaths) and compares the answer with the model's diff. An outcome change without a
notification is shown to be missed, which is why condition 2 matters.

**Offline results (2026-11-18, pure C++, no Lua involved):**
- `sensor_nochange_test.exe`: PASS. 3000 worlds, 144,000 scans with exactly the model's ids, order and no-change
  decisions; 17.8 M locks and 15.2 M filters with balanced use counts; 59,695 entities whose entries point at different
  trackers.
- sensor_incr: 28,915 checks (22,166 no change / 6,749 changed), 0 wrong. It re-tested 13,676 of 8.8 M entries.
- **Mutations, each caught (FAIL):** de-dup after the lock, no size check, no liveness check, no "gone" check for
  notified ids, no membership compare.

**Second read by the MT chat (2026-11-18, shared note `sensor_cuts_review.md`) and what changed:**
- 6.5's skip is side-effect free. The no-change path writes only +0xF8 and the perfmon xchg. The local hash map,
  buckets and seen vector live in inline stack pools, so a typical update makes no heap allocation. The diff only
  reads. The `sensor_dedup` stub restarts on an empty vector. Tracker-map writers: none besides the ctor `0x680D10`,
  `0x683330` and the dtor (field-access search over the SensorTracker range).
- **Fixed (flag order):** +0xF8 is now cleared before the re-scan, as the engine does. A tile notification during the
  re-scan then queues the sensor like the engine would. If the original then runs and clears the flag again while
  the sensor is queued, the flag is set back. Notifications during the re-scan are counted (`notifications during
  its own re-scan`, expected 0); the tile hook is installed for `sensor_nochange` too.
- **Fixed (liveness):** the plain load also requires the entry's pointer to be non-null, as the engine's `p != 0`
  test does. The record also keeps the Sensor object (+0x68): a new Sensor means a new Map, so not eligible.
- **Gap in condition 2 (closed 2026-11-18, same evening):** the filter is per {entity, kind},
  not per tracker. `0x654C90` builds the key {entity id, tracker+0x0C}. `0x64FA00` iterates **every** tracker in that
  `grid+0x1E8` record and keeps the **last** intersect result (no early exit after `call [rax+10h]`). With 2+
  trackers of one kind, a far or empty tracker that is (or was) last can flip the answer without notifying the
  sensor's tiles: it is created or destroyed, or the record's table rehashes.
  - **Fix:** every alive first occurrence's record is looked up with the engine's own find (`0x66D760` on
    `grid+0x1E8`, end iterator as `0x64FA00` computes it, count at record+0x58, under SEH). An entity whose record
    holds != 1 tracker **now or at the sensor's last update** is re-tested every update. The per-sensor list comes from
    the last complete scan; the full scan of `sensor_nochange` collects it too.
    - != 1 covers a far tracker created (1 -> 2), destroyed (2 -> 1, via "at the last update"), a reorder (2+), and a
      record that vanished (0).
    - A failed lookup also counts as != 1, so the safe direction is "re-test".
  - Log: `entities re-tested every update for != 1 tracker` (avg per eligible update). If it is close to the ~71
    entries, the lookup is failing and `sensor_incr` costs about what `sensor_nochange` does.
  - Offline: the model now uses the engine's rule (per {id, kind} record, last registered tracker, false when empty)
    with 2-3 trackers per entity for 1 entity in 6. New changes send no notification: a tracker no list holds is
    registered / unregistered, and a record's order rotates. PASS: 28,635 checks, 0 wrong, 9.7 multi-tracker ids per
    check. Mutations: no multi rule -> 86 wrong; no "at the last update" -> 9 wrong (both FAIL as they should).
**Possible optimization (not built; MT chat's idea + its decompile reading, 2026-11-18):** replace the per-entry record
find with a per-entity membership stamp.
- The answer for {entity, kind} changes without notifying a tracked tile only when the record's membership changes,
  or when its last tracker moves into a tile the still sensor does not track.
- Mechanism: a u32 array indexed by hash(entity id), stamped with a global sequence on each record write. Re-test an
  unnotified first occurrence whose stamp is newer than its sensor's last update; collisions only add re-tests.
- Plus a GridTile-constructor epoch (already hooked) per record: tiles built on demand by `0x652B00` inside a still
  sensor's cube are untracked.
- Record writes, from the decompile:
  - insert `0x648640` (misnamed `_Func_impl<lambda_46c872a7...>`), called from `0x658250` / `0x6589E0` / `0x65FB80`;
    it calls `0x65CA60` first;
  - remove `0x65CA60`;
  - whole record `0x65D3A0` (reached through a callback);
  - clear: the NavGrid destructor `0x6441D0`.
  - Cross-check: `grid+0x1E8` / `+0x228` are referenced only by these and `0x64FA00`, and the inner get-or-create
    functions have single callers.
- Saving: about one find per alive entry, ~0.2-0.4 ms/tick on the 200 save. Worth it only if the "on" run shows
  `sensor_incr` paying off.
Log lines: `sensor nochange` and `sensor incr` per minute (counts, us per skip, why not eligible, verify mismatches).
Next: a 200-save verify run (`sensor_nochange=2`, `sensor_incr=2`: 0 mismatches expected, plus the multi-tracker count),
then a plain "on" run (`sensor_nochange=1`, `sensor_incr=1` if the verify run has 0 mismatches) vs jb8_200 / pathprobe_200, judged by physics ms/tick, server busy ms/tick,
frames >= 50 / >= 75 ms and t/s. Both go through the coordinator; the default flip needs the user's OK.

### 6.7 Game runs (2026-11-19, 200 save, 15 min each, from this branch; base column = base_200 20261117_100809)
- **Verify run sensors_verify_200 (20261119_000536)**, `sensor_nochange=2, sensor_incr=2`; the original always runs.
  - `sensor_nochange`: 4,133,438 decisions compared, **0 mismatches** (0 skip-with-change, 0 id-set); 0 notifications
    during its own re-scan.
  - `sensor_incr`: 3,180,574 "no change" answers checked by the full re-scan, **0 mismatches**.
  - Record counts read: 1: 505.8 M, 2: 6.2 M, 3: 31.4 M, 0 unreadable / missing. So +0x58 is the record's tracker
    count, and ~4.8 entities per update are re-tested for it.
  - The 8,172 outside Map writes (load / clear) all happened at load, before the first sensor update.
  - 0 asserts, 0 script errors, 0 AI CHECKs.
- **"On" run sensors_cut_200 (20261119_002231)**, `sensor_nochange=1, sensor_incr=1`:

| 200 save | t/s | physics ms/t | server busy ms/t | jobs ms/t | A* ms/t | idle ms/t | frames >= 50 / >= 75 / >= 100 ms | Lua >= 100 ms | frames > 66 ms | errors |
|---|---|---|---|---|---|---|---|---|---|---|
| base game (base_200) | 12.71 | 6.28 | 77.33 | 39.27 | | 0 | 11,367 / 1,386 / 531 | 202 | 16.1 % | |
| jb8_200 (20261118_164606) | 18.93 | 4.56 | 48.94 | 22.16 | 17.35 | 2.23 | 1,483 / 350 / 208 | 120 | 3.7 % | 0 |
| pathprobe_200 (20261118_210459) | 19.05 | 4.55 | 46.85 | 20.30 | 15.57 | 4.03 | 1,310 / 290 / 154 | 100 | 3.2 % | 0 |
| **sensors_cut_200** | **19.08** | **2.58** | 47.80 | 23.41 | 18.38 | 2.99 | **1,332 / 299 / 172** | 109 | 2.9 % | 0 asserts, 0 script errors, 0 CHECKs |

  - Frame counts come from `slow_iterations.tsv` inside the measure window. For jb8 / pathprobe / base the window is
    the 900 s before the last hook.log line + 6 s (calibrated on runs with a logged start: +-10 s).
  - **Physics -43 % (4.56 -> 2.58 ms/tick)**, t/s and spike frames unchanged within noise.
  - As predicted (MT chat), the saved time goes to pathfinding: jobs +1.3-3 ms/tick, A* 18.4 ms/tick.
  - Per update: `sensor_incr` skips 3.09 M of 4.18 M updates at 4.3 us (re-testing 14.4 entries), `sensor_nochange`
    skips 0.51 M at 7.7 us. ~0.57 M (14 %) run the original after a wasted re-scan (8.6 us).
  - The engine's average update was ~18.5 us.
### 6.8 `sensor_mt` (item 22, built 2026-12-04 on branch sensor-mt; off by default, needs `sensor_nochange`, 2 = verify)
- **Why:** 405 save at 4x (run 20261204_151903): physics 8.65 ms/t, contents updates 7.74 ms/t (453 per tick). Still
  sensors 6.4 ms/t (4.85 M of 5.49 M unchanged by `sensor_incr` at 7.7 us; 0.64 M changed -> original), moving sensors
  0.36 M at 46 us. The tick ends at 48.2 ms, past the job deadline at 43.9 ms.
- **Hook:** `0x662030` (the dirty-sensor loop; prologue 6 bytes stolen). Its list is the NavGrid's dirty
  `unordered_set<shared_ptr<SensorTracker>>` (grid+0x420: head pointer +0x428, size +0x430; node {next, prev,
  shared_ptr}); the original move-constructs it (`0x63F3C0`, order kept) and calls `0x683C50` per node in list order.
  - **Prep** (server thread): read the list; serial = Sensor gone, a second tracker of the same Sensor (later in the
    list), tile cache unreadable; tile caches and `sensor_incr` eligibility from the `sensor_nochange` records (the
    records are built in one pass, read in a second; a drop in between -> the tick runs serially).
  - **Phase A** (up to 3 workers = physical cores - 2, plus the server thread, claiming sensors one by one):
    `sensor_mt_core.h` `mt_compute` = `sensor_incr`'s check when eligible, else the full scan with the passing entities'
    weak_ptr values; Map equal -> no change; else the entities in the engine's local-map order.
  - **Phase B** (`hk_sensor_update`, list order): no change -> +0xF8 cleared under the perfmon state (as
    `sensor_nochange`'s skip); changed -> `mt_apply` = the engine's own diff with the engine's functions: Sensor lock
    `0x687E30`, node copies (weak + 1), per entity in local-map order "find, not there -> `dm_map_adding`" (thunk
    `0x3F1D9`), the Map walked with the engine's iterator thunks (`0x58602` begin, `0x237C7` end, `0x7E541` !=,
    `0x7B29C` *, `0x4CF5F` ++) AFTER the adds, `dm_map_removing` (thunk `0x18525`, key by value) in that order, then the
    node and Sensor releases. Same calls, arguments and order as `0x683C50` from `0x684A28` on.
- **The local map's order (`0x683C50`):** a tr1-style hash map on a node pool, B = `0x2D23A0`(lower_bound) of
  `0x2D24C0(0x41)` (largest table prime <= 0x41) over the 256-entry table at `0x1B8F070` = **61** (read at install and
  logged), max load factor 10000 (rehash only past 610,000 elements; refused at B * 5000). New node at the HEAD of
  bucket `(uint64)(int64)id % B`; iteration = buckets 0..B-1, each chain from its head -> bucket ascending, scan order
  descending.
- **Exactness guard (world epoch `g_mtWorld`, server thread):** bumped by tile notifications, sensor tile walks, nav
  tile constructors, SensorTracker destructors, contents Map loads / clears and any luabind pcall (`0x10D6240`) while
  the loop runs (a synchronous trace; stock and ACE trace sensors asynchronously). Off-thread record drops count too.
  From the first sensor whose turn comes after it moved, or whose list position does not match, the rest of the tick
  runs the serial path. Serial ticks: log level >= 5, fewer than 16 sensors, list unreadable, records dropped in prep,
  after a phase A fault (then for good).
- **Records:** an applied sensor's record is left as the serial path leaves it (notifications taken before the apply,
  validated after, this update's multi-tracker list). The `sensor nochange` / `sensor incr` log lines now count the
  serial path's updates only; threaded ones are in `sensor mt`.
- **Verify (= 2):** phase A runs, the original applies with its Map calls recorded at the census call sites: no change
  -> no calls; changed -> the adds (key, weak value, order) equal phase A's prediction, removes = the Map's count minus
  the kept ids, distinct, none passing; the Map afterwards holds exactly the passing ids. Mode 1 checks that last
  point after every apply ("post-apply bad").
- **Offline test** `hook\test\sensor_mt_test.cpp` (`build_sensor_mt_test.cmd`, mutants `sensor_mt_mutants.ps1`):
  engine model of `0x683C50` (linear de-dup, head-insertion buckets, Map model whose order changes as it grows or
  loses keys, iterator functions) vs prep + phase A on 0 or 3 threads + phase B, 3,200 ticks with `sensor_incr`
  records across ticks (notified changes plus unnotified multi-tracker record changes), shared Sensors, dead
  Sensors, negative ids: same Map calls in the same order, same end Maps, use / weak counts and +0xF8 flags; a
  synchronous callback inside an add that changes the world: the fallback matches, without it 552 of 1,147 ticks
  differ.
- **Log:** hook.log `sensor mt` (per minute): ticks threaded / serial by reason, updates threaded (by workers), no
  change (by `sensor_incr`) / changed (adds, removes), serial updates by reason, prep + phase A / phase B / loop ms per
  threaded tick, post-apply bad, verify mismatches by kind. summary.txt `sensor_mt_*` rows.
