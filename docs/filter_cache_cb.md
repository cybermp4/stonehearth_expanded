# filter_cache_cb: what it is, what the probe found, and P1 (filter_req_comp)
AI chat, 2026-11-22. Longer working notes: shared note `filter_cache_cb_plan.md` (sections 1-12).
Ported to main for 1.1 on 2026-12-03 (from branch ai-perf 5caf772 + 5e24be5; new paths and names after the
native/ -> hook/ move and the stonehearth_expanded rename). ACE's `periodic_interaction_current_action.lua` is the same
file in Workshop 0.9.6.21b, 0.9.6.22b and 0.9.6.22c, so PATCH 76's line pins apply to all three. Still not measured in game.

## 1. What the perf panel's filter_cache_cb measures
- It is engine perf category 14: the wall time of every Lua filter function called from C++.
- Two invokers set it:
  - 0xB87630: FilterResultCache filters (fast calls, doors, BFS);
  - 0xE90A90: spatial cache and item path finder filters.
- A spatial cache exists for each filter function and is never destroyed. Its filler runs the filter:
  - on every entity when the cache is made;
  - on every added entity;
  - on every reconsidered entity. Each `stonehearth.ai:reconsider_entity` is pushed into every filler (0x77D950 ->
    0xB33BC0).

## 2. Probe run fprobe_405_4x (runs\20261122_200634, main 6471585)
Setup: 405 town, 4x, -Playtest, -SegmentHeap; `filter_probe=1`, `job_lua_diag=1`, aifix `reconsider_probe`.

- **Burst after the load.** Minute 1: 5.39 M Lua filter calls, 6.1 s, 10 % of that minute's wall time. The panel's
  19.5 % was a snapshot inside this burst.
- **Steady state.** About 0.9 ms per tick: ~1.2 % of server time and ~14 % of the job phase. The job phase is
  deadline-bound, so cutting this frees job budget (A*, item finder); it does not lower ms per tick.
- **Fan-out.** 4-14 reconsiders per second, each checked by ~500 fillers: 3.83 M checks queued in 15 min.
- **One ACE action is half of it.** `periodic_interaction_current_action.lua:38` builds one spatial cache per
  hearthling (`filter_from_key` keyed by the hearthling's id).
  - 368 caches, none ever holding an entity.
  - 7.55 M calls: 64 % of all filter calls and 51 % of filter time.
  - Most of the post-load burst: each new cache checks every entity once.
- **Cost per call.** 1.0-1.9 µs. About half of it is the C++ invoker around the Lua call: job_lua_diag times the Lua
  part of the commonest filter at 0.5 µs of its 1.0 µs.
- **Probe gap.** The answer-change columns of filter_probe.tsv are all 0. The cause is not established:
  - it is not a moved pointer: the spatial invoker takes the entity as a `weak_ptr` by reference;
  - more likely the 1-in-16 sampling mask `((ptr >> 4) & 15) == 0` never matches, because entity objects are
    allocated with a larger alignment.
  - It only matters for a memo of pure filters (E2), which turned out small, so it is not fixed.

## 3. P1: `filter_req_comp` (exact; on by default; hook\src\filter_req.h + stonehearth_expanded_ace PATCH 76)
- **Lua side** (`mods.stonehearth.stonehearth_expanded_pi_filter_native`, default 1):
  - while ACE's `PeriodicInteraction:start_thinking` runs, the function `filter_from_key` returns for its namespace is
    listed in `stonehearth_expanded_ace._req_component` as `function -> 'stonehearth_ace:periodic_interaction'`
    (`[0]` = marker `stonehearth_expanded_req_component`);
  - it is listed only once it is shown to be ACE's closure of lines 38-40 (source and line span, as every ACE patch
    checks);
  - the filter's own code (`_interact_filter_fn`, lines 8-16) returns false for any entity without that component.
- **Native side** (`hook\features.ini filter_req_comp=1`; 2 = verify; 0 = off): at the spatial cache invoker 0xE90A90
  (byte-checked; shared with filter_probe), a call of a listed filter is answered with false, with no Lua call, when:
  - the function the cache calls now is listed for that component in a marked listing (checked on every call, so no
    answer survives a save load or a changed listing);
  - the entity (`weak_ptr`) is alive;
  - the entity has no component of that name. This is checked with the two lookups `Entity:get_component` makes
    (om::Entity::get_component 0x633A10): `GetComponentLocked` 0x62AD50 (native component), then the Lua component map
    0x62C2B0. Both are byte-checked at install. Empty from both means `get_component` returns nil, so the filter
    returns false.
- **Everything else runs the Lua filter as before:** entity with the component, expired or empty entity, any error.
  Same calls, same answers.
- **Verify mode (`filter_req_comp=2`):** the Lua filter still runs on every call that would be answered here, its
  answer is returned, and disagreements are counted (hook.log `filter_req_comp VERIFY`, summary.txt
  `filter_req_comp_verify_disagreed`). This is the in-game check.
- **Counters:** a hook.log line at the first answer and every 5 minutes after; summary.txt `filter_req_comp_*`.
- **Expected gain:**
  - most of the ~7.5 M calls per run drop from ~1 µs to roughly 0.2-0.3 µs: per-call listing check, two map lookups and
    the interned name;
  - that is about 5-6 s per 15-min run: most of the post-load burst, plus ~0.4-0.5 ms per tick of job budget;
  - ticks per second barely move (deadline-bound job phase). Not measured in game yet.

### Offline tests
- `tools\luarun\tests\pi_filter_native_test.lua`:
  - runs the real stock `ai_service.lua`, the real ACE `periodic_interaction_current_action.lua` and the whole mod file;
  - passes on our Lua DLL, the original one and LuaJIT;
  - covers: applied by default, off with 0, a moved start_thinking stands down; the same think output for 40
    hearthlings with and without the patch; `filter_from_key` restored after every think and after an error inside
    ACE's think; the listing holds exactly the 40 filters; a foreign `filter_from_key` wrapper is not listed;
  - checks the premise on 20,000 random entities: no component means false;
  - 3 mutations fail it (other line span, wrapper left in place, no closure check).
- `hook\test\frq_test.cpp` (`hook\test\build_frq_test.cmd [lua dll]` builds it into hook\build\test, runs it and its 4
  mutants; `frq_test.exe <lua dll> [calls]`):
  - uses a real Lua state with the listing as PATCH 76 builds it, engine-layout invoker objects and `weak_ptr`s, and
    mocks of the two lookups;
  - runs 200,000 random calls with listing edits, function swaps behind the same object, and two Lua state restarts;
  - a stale listing reference to an unmarked table is refused;
  - results: 0 unsafe answers, reference counts balanced, Lua stack untouched; passes on two Lua DLLs;
  - 4 mutations fail it (no per-call listing check, no marker check, no Lua component lookup, an expired entity
    treated as "no component").

### In-game check (needs a slot)
- One "on" run of the 405 town at 4x with `filter_req_comp=2` (verify): 0 disagreements, and the answered count close
  to the periodic-interaction call count.
- Then one with `filter_req_comp=1` against fprobe_405_4x: filter time in minute 1 and in the steady state.

## 4. Ranked exact cuts (from the probe)
1. **P1 filter_req_comp** (above).
2. **E1, a cheaper invoker** (read the result from the stack; one category write pair). Maybe 0.15-0.25 µs per call,
   2-3 s per run. Not started.
3. **E2, a memo of pure filters** (e.g. restock_director:1146, pure in the uri). At most ~1 s per run. Dropped.
