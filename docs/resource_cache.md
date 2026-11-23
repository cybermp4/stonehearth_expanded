# Resource manager lookup cache on the server thread (memory lever 2)

Status 2026-11-22: **measured, no-go: `rm_cache` stays 0** (code kept; `=2` stays as the census tool).
- It is exact in game: 0 mismatches in 4 runs.
- But the server's path lookups take only ≤ 0.022 ms/tick at 1x and ≤ 0.038 ms/tick at 4x in all, lock waits
  included, on the 200 save. No cache can save more than that, and the threshold was 0.1 (section 5).
- The whole resource-manager area on the server, the two callback lookups included, is ~0.09 ms/tick at 1x.
Code: `native\hook\rm_cache.h` (own header), `native\test\rm_cache_test.cpp`. Branch `res-cache`.
Task: trade a little RAM for server speed with an exact cache of the resource manager's lookups (memory_levers.md
lever 2; roadmap 4, "Resource manager mutex").

## 1. What the server's resource lookups do (engine build TDS 0x5C33BC76, named decompile)

The ResourceManager (`rm`) has one recursive mutex at `rm+0x450`. The server, client and UI-request threads all take it
for every lookup.

| function | what it does under the mutex | engine cache |
|---|---|---|
| `0x7165F0` script_path(rm, out, path) | path of a `require` (only caller: `ScriptHost::require_script 0xC71C30`, which then checks its loaded-module map) | `rm+0x590` "canonicals", key = path |
| `0x70FD10` overriding_path(rm, out, path, ext) | a resource path after mod overrides (16 callers: JSON lookup `0x723D40`, mixins / overrides, Material, cursors, obj files ...) | the same map, key = path [+ `":ext="` ext] |
| `0x724860` lookup_manifest(rm, mod, callback, x) | builds the mod's manifest and runs the callback with it (RPC routing `LuaModuleRouter`, `dm_object_rpc_lua`, module creation) | none of its own |
| `0x723C80` lookup_json(rm, path, callback) | get-or-load the JSON (`0x723D40`, cache `rm+0x518`) and runs the callback with the node | `rm+0x518` (never evicted) |

The canonicals map `rm+0x590` (memory category "res_manager_canonicals") is a sparse hash `std::string -> std::string`.
- **Hit path** of both path lookups: lock, find(key), initialize `out` as an empty string, then the engine's
  `std::string::assign(value, 0, npos)` (`0xE5560`), unlock, return `out` (`0x7165F0` and `0x70FD10` read the same way,
  lines checked in the decompile).
- **Miss path:** compute the value (mod list `rm+0x48`, overrides, path canonicalisation through `0x726960`), insert it
  under the key, return it. A failure (not a `.lua` file, an invalid path) throws a C++ exception and inserts nothing.
- **An entry never changes once inserted.** The only writers of `rm+0x590` are:
  - the two lookups' inserts;
  - the ResourceManager reset `0x72B5A0`, which clears every map under the mutex (reload at game load);
  - manifest hot-loading `0x71A8B0`, which clears it (dev hot-load);
  - the constructor `0x727130`;
  - `0x72D6A0`, which is dead code (`unref_`).
  The two client perf-counter functions only read its size.
- Both lookups key on the same map. An `overriding_path` without `ext` and a `script_path` of the same path share one
  entry, and the first one to insert it decides the value for both. That is the engine's behaviour, and a copy keyed
  per lookup keeps it, because the entry never changes.

**Profile** (`survey_prof_200`, run 20261121_214051, 200 save at 1x, `native_prof=2`; 1 % of the server thread is about
0.52 ms per tick):
- `mtx_do_lock` self is 0.41 %. Pairs: `<- 0x7165F0` 0.19 %, `<- 0x724860` 0.17 %. Those are the server waiting for the
  mutex while another thread holds it; the client converts JSON for Lua inside `0x723C80`'s callback.
- Path canonicalisation (boost `0x14B8A10` + `0x14B8710` self) is 0.27 %. `canon_memo` already removed the rest.
- So the ceiling of lever 2 is about 0.36 + 0.27 = 0.63 % = **0.33 ms/tick**. The part an exact copy can remove is the
  path lookups' lock (the `0x7165F0` pair, ~0.1 ms/tick) plus the map work of their hits.

## 2. What can be cached exactly, and what cannot

- **The two path lookups: yes.**
  - Their result is a string, and the engine's value for a key never changes until a reset or hot-load.
  - A copy of every (lookup, rm, path, ext) -> value the engine returned is therefore the engine's own answer, as long
    as it is dropped whenever the map can be cleared.
  - Memory: one entry per distinct key the server looks up.
    - The 200 save's load alone gives ~12k `overriding_path` keys (every entity / JSON file) and ~500 script paths.
    - Entries are allocated one by one (~100 B plus the strings). The index is 16 B per slot, starts at 32,768 slots and
      doubles when half full.
    - Capped at 131,072 keys (~45 MB worst case in the offline test; a game should need a fraction of that, measured
      in section 5).
    - The first build had a fixed 16,384-slot table. It was full at 12,288 keys right after the load (section 5,
      verify run 1).
- **The manifest and JSON lookups: not with a copy.**
  - They run a callback under the mutex with a libjson node. libjson parses lazily (reading a child can parse it) and
    counts node references without atomics.
  - The mutex is what keeps the server and the client from touching the same cached node at once.
  - Calling the callback outside the mutex would need a private deep copy per server key (the 10-30 MB of the memory
    note), and the callbacks' own work (JSON -> Lua conversion) would stay.
  - `rm_cache=2` only times them (census), to see whether that is worth a later step.

## 3. Design (`native\hook\rm_cache.h`)

- **Server Lua thread only** (`g_serverTid`). Client, UI and loading-time calls run the engine's function unchanged.
- **Invalidation.** Hooks on reset `0x72B5A0`, hot-load `0x71A8B0` and the constructor `0x727130`:
  - each one bumps a generation counter on entry and on exit, and holds a "busy" count while it runs;
  - an answer from the copy needs busy = 0 when the lookup starts and the entry's generation to be the current one;
  - an insert needs that and no change by the end of the call (busy 0, same generation);
  - so a reset that overlaps a lookup in any way leaves no answer and no entry behind;
  - while a reset runs on another thread (it holds the mutex), the server does not answer from the copy, so nothing can
    come out older than a state the server has already seen.
  - The lookups are installed only if all three invalidation hooks are.
- **`rm_cache=1` (on).** A server-thread hit builds `out` the way the engine's hit path does: an empty string, then the
  engine's own assign `0xE5560` (the engine's allocator, the same capacity). It does this without the mutex.
  - 1 in 256 hits also runs the engine's function and compares. A mismatch is logged and that entry is never used again.
  - Misses, throws (not stored), keys over 1,024 bytes and other threads take the engine's path.
- **`rm_cache=2` (verify / census).** The engine's function runs on every call. For keys that mode 1 would answer:
  - the engine's result is compared with the copy (`rmc_*_srv_mismatches`; a reset during the call is not compared:
    `gen_race`);
  - its time is summed (`rmc_*_srv_engine_hit_ms`: what mode 1 removes, lock waits included);
  - the copy's lookup is timed (`rmc_*_srv_lookup_ns_avg`).
  It also times `0x724860` and `0x723C80` on the server and other threads.
- **Other details.**
  - The table is used by the server thread only. The 10 s report reads counters, never entries.
  - Exceptions from the engine pass through the hooks (counted, rethrown).
  - The sites were checked against the deployed DLL (prologue bytes compared before patching; the original-function
    slot is set before the jump goes live).
- **Output.**
  - `summary.txt`: `rmc_*`, per lookup `rmc_script_*` / `rmc_override_*`, census `rmc_manifest_*` / `rmc_json_*`.
  - `rmc_timeline.tsv`: cumulative server totals every 10 s, for window deltas.

## 4. Offline test (`native\test\rm_cache_test.cpp`)

**The emulated ResourceManager follows section 1:**
- a recursive mutex and a canonicals map;
- hit = empty string + "engine" assign; miss = computed value with a different capacity;
- non-`.lua` script paths and `bad/` override paths throw;
- reset / hot-load clear the map and change the state, the constructor makes a new state;
- the values carry the state generation, so a stale answer is visible.

**Keys:**
- long and SSO-length paths;
- `"a"` + ext `"b"` against `"ab"`;
- the empty key;
- a 1,100-byte key (not stored);
- a miss that itself calls `script_path` through the hook (nested);
- two RM objects.

**Results 2026-11-22: PASS.**
- **A, exactness (3 seeds x 300k operations, one reset / hot-load / constructor every ~20k operations).**
  - Mode 1 and mode 2 give the same results, capacities and throws as the engine alone (0 differences).
  - Mode 2 has 0 mismatches.
  - Mode 1 answers 195-207k calls from the copy, and engine calls + copy answers = the reference's engine calls exactly.
- **B, a planted writer** that changes entries behind the copy: detected by mode 2 (830 mismatches) and by mode 1's
  1-in-256 check (2).
- **C, server and client threads at once.** The client makes ~11 M lookups and ~60k resets / hot-loads per run.
  - 0 stale server answers (each one belongs to a state current during its call) and 0 mismatches, in 5 of 5 runs of
    600k server calls per mode.
  - The first version had a window between the engine's clear and the hook's exit bump. The test found it, and the
    busy count closes it.
- **D:** the census hooks count server and other-thread calls separately.
- **E, index growth** (added with the growable index): 150k distinct keys, two passes, every answer compared with the
  engine.
  - 0 wrong answers.
  - The index grew 3 times (32,768 -> 262,144 slots) and the cap held: 131,072 entries, the rest counted `full`.
  - The second pass answered 130,560 calls from the copy (the other 512 were 1-in-256 checks). 44.9 MB at the cap.

## 5. In-game runs

### Round 1 (2026-11-22, main b403e55, hook from fd222ee = the first build with the fixed 16k table)

**Setup:**
- 200 save (1794936607895), `-Playtest` (every fix on), 15-min windows starting at elapsed ~79 s.
- **Exe: the stock exe (classic NT heap).** It was not the segment-heap exe that was asked for.
  - `bench_run -Playtest` takes only the play-test switches; the segment heap needs `tools\segheap.ps1 -Apply`, and the
    dev copy had the stock exe at the time.
  - The S2 baselines ran on the segment-heap exe.
  - The heap type shows in `mem_heaps.tsv`: the segment heap is 1 heap on a round address, the stock exe 9 heaps.
- 0 asserts in all 4 runs; no script errors.
- Baselines: S2's `scale_200_1x` (20261122_094512) and `scale_200_4x` (20261122_105128), on main ddb7e40.
- Window numbers are `rmc_timeline.tsv` differences (scratchpad `rmc_window.ps1`).

| run | mode | t/s | server busy ms/t | lua_update ms/t | private MB at 15 min |
|---|---|---|---|---|---|
| S2 `scale_200_1x` (baseline) | - | 19.14 | 46.31 | 14.65 | 7,919 |
| `rmc_verify_200` 20261122_134929 | 2 | 19.11 | 46.02 | 13.79 | 8,294 |
| `rmc_on_200` 20261122_142235 | 1 | 19.08 | 46.94 | 14.16 | 8,249 |
| S2 `scale_200_4x` (baseline) | - | 16.18 | 56.25 | 26.88 | 8,114 |
| `rmc_verify4x_200` 20261122_140603 | 2 | 16.14 | 56.54 | 26.24 | 8,574 |
| `rmc_on4x_200` 20261122_143906 | 1 | 16.17 | 56.44 | 26.35 | 8,611 |

- **Speed:** within noise in both directions. The heap type does not change speed: segval measured 19.10 vs 19.08 t/s
  at 1x and 16.34 vs 16.19 at 4x.
- **RAM:**
  - The cache held 12,288 keys, `rmc_bytes` 3.95 MB.
  - The +330-500 MB over S2 is the heap type, not the cache and not the newer main.
  - At 15 min, stock-exe runs at 4x: `survey4x_200` (2026-11-21) 8,524, `wsr_off4x_200` 8,555, rmc 8,574 / 8,611.
  - Segment-heap runs at 4x: S2 8,114 and `safety_200_4x` 8,073.
  - At 1x, the stock exe overnight (6 runs) gave 8,092-8,370 and rmc 8,249 / 8,294; the segment heap (S2) gave 7,919.
  - The Lua slab (1.47-1.55 GB), the client Lua and the GL textures are the same in every run. The difference is the
    engine's process heap.

**Exactness (whole runs):**
- Mode 2 verified 489k (1x) and 602k (4x) `script_path` results and 44k `overriding_path` results: **0 mismatches**.
- Mode 1:
  - it answered 496k (1x) and 602k (4x) `script_path` calls from the copy;
  - its 1-in-256 checks (1,946 + 2,360 script, 174 + 174 override) found **0 mismatches**;
  - 2 resets and 2 hot-loads per run invalidated the copy as designed.

**Census over the windows (server thread, engine time including lock waits):**

| | 1x calls/tick | 1x engine time | 4x calls/tick | 4x engine time |
|---|---|---|---|---|
| `script_path` (require) | 6.1 | 403 ns per hit -> 0.003 ms/tick | 16.0 | 414 ns -> 0.006 ms/tick |
| `overriding_path` | 5.6 | 3.5 µs -> 0.019 ms/tick | 19.2 | 1.65 µs -> 0.032 ms/tick |
| manifest lookup + callback (census) | 2.5 | 0.017 ms/tick | 6.6 | 0.050 ms/tick |
| JSON lookup + callback (census) | 0.3 | 0.052 ms/tick | 0.6 | 0.117 ms/tick |

- **The ceiling.**
  - A cache can save at most the engine time it replaces, whatever the table size.
  - For the two path lookups that is **≤ 0.022 ms/tick at 1x and ≤ 0.038 ms/tick at 4x**.
  - The first build's table was full after the load, so most `overriding_path` keys were never stored. A growable
    index (27cecea) fixes that, but it cannot raise this ceiling, so no second round was run.
- **Where the estimates went wrong.**
  - Section 1's profile estimate (0.36 % lock waits, about 0.19 ms/tick) and the early-game spot check (12 µs per
    `overriding_path` call in the first minute) were both too high.
  - The direct timing shows the whole resource-manager area on the server at about 0.09 ms/tick at 1x.
- **During the load** the server makes ~400k `script_path` lookups at ~4.5 µs each (lock waits while the client loads).
  Mode 1 answers them from the copy, but "server loaded after" stayed at 47 s. The server still waits for the client's
  other lookups.

**Decision (go / no-go below): no-go.** `rm_cache` stays 0; roadmap 4, "Resource manager mutex": measured, no gain.

### Go / no-go (written before the runs)

- **Exactness:** the verify runs at 1x and 4x must show `rmc_*_srv_mismatches` = 0. The mode-1 run must show 0 mismatches
  in its sampled checks.
- **Gain:** the census estimate over the measure window must reach at least **0.1 ms/tick** on the 200 save. The
  estimate is engine time on the keys mode 1 would answer, minus the copy's lookup and assign. Below that, `rm_cache`
  stays off (code kept, documented).
- A timing run cannot resolve 0.1 ms/tick (`lua_update` varies more than that between runs). So the census is the
  measure of the gain, and the timing run must show no loss: ticks/s at 4x and server busy ms/tick at 1x, plus RAM.
