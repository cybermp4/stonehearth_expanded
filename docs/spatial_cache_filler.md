# SpatialCacheFiller: why it costs 0.9 ms/tick at 1x and 2.5 at 4x (MT A* chat, 2026-11-19, investigation only)
Sources: summary.txt / jobs_timeline.tsv / hook.log of 5 runs, stock Lua (stonehearth.smod 1.1.0.949, read only), ACE
(read only), decompile (`SpatialCacheFiller::Work` 0xB34050, `spatial_cache_filler_reconsidering` 0xB33BC0,
`FUN_18077d950`). No build, no launch.

## Numbers
| run | speed | fill calls per tick | µs per call | ms per tick | ms per 1x-tick of game time |
|---|---|---|---|---|---|
| dayfinal_200 (123253) | 1x | 347 | 3.14 | 1.09 | 1.09 |
| hclong_200 (131954) | 1x | 415 | 2.24 | 0.93 | 0.93 |
| hclong4x_200 (141348) | 4x | 550 | 4.66 | 2.56 | 0.64 |
| hcfloor4x_200 (145635) | 4x | 453 | 5.79 | 2.62 | 0.66 |
| hcpath4x_200 (152340) | 4x | 418 | 5.34 | 2.23 | 0.56 |

- **Per game time the fill does less at 4x.** Per tick it does 2.4x more: each tick carries 4x the game time, with ~30 %
  more calls and ~80 % more work per call.
- **The fill jobs only accumulate** (hook.log census, "seen so far" = "worked in the last 60 s" every minute):
  - 4x: 435 at 5 min, 692 at 17 min, 1,009 at 33 min, 1,143 at 41 min;
  - 1x: 370 -> 431 in 15 min.
- At 4x, fill time per tick follows that count: 1.74 ms/tick at 5-10 min, 2.53 at 15-20, 3.13 at 25-30, 3.69 at
  30-35. It falls only when the colony collapses (population 205 -> 61 in the last 15 min).

## Why: one filter check per (reconsidered entity x spatial cache), forever
1. **One immortal spatial cache per filter function.** `ai_service.lua:632-641` (the default branch, `safe_spatial_cache`
   off) makes a cache once per `filter_fn` and never destroys it (`NOOP_DESTRUCTOR`). The stock comment in
   `restock_director.lua:317` says the caches are immortal and need fixing someday.
   - Filter functions come from `filter_from_key(namespace, key)`. Keys include player ids, materials, uris, qualities,
     job levels, categories, storage filter keys, crafter entity ids (`work_at_workshop_type.lua:80`), and so on.
     Stock and ACE together have 61+ files with such keys.
   - Every new key ever used adds a cache, and with it a fill job, for the rest of the session.
2. **Every reconsider reaches every cache.**
   - `AiService:_call_reconsider_callbacks` (`ai_service.lua:130-162`) ends with
     `_radiant.sim.reconsider_entities(reconsidered)`.
   - Natively that is `FUN_18077d950`: for each spatial cache in the simulation's list, then for each entity in the
     table, it calls `spatial_cache_filler_reconsidering` (0xB33BC0). That pushes `{id, 4}` onto the fill job's
     changed list and wakes the job at priority 5.0.
3. **Each `{id, 4}` entry is a filter call.** `SpatialCacheFiller::Work` (0xB34050) handles up to 128 entries per call:
   - "starting entities": filter, then add;
   - changed entities: kind 1 add (filter), **kind 4 reconsider (filter, then update the cache with the result,
     0x79AB90)**, kind 3 remove, kind 2 move (re-insert if present, no filter).
   - The filter is the cache's `std::function`, which calls the Lua filter function for stock and ACE filters.

So the fill cost is roughly reconsidered entities per tick x live caches x one Lua filter call. Both factors grow at 4x:
- reconsiders scale with game time per tick (items picked up, dropped, crafted, leased);
- the cache count grows with the game time played (new keys).

This is also why all 1,143 fill jobs "worked in the last 60 s": every reconsider wakes all of them, including caches no
search has used for half an hour.

## Cuts, ranked
1. **Measure first (diagnostic, observe only; small Lua probe, not built).**
   - Wrap `stonehearth.ai.create_spatial_cache`. Every new item search or ipf search calls it, so it gives each
     cache's description, filter key, creation time and last-use time.
   - Count the entities in `_reconsidered_entities` at each `_call_reconsider_callbacks`.
   - Log every 60 s:
     - caches total, used in the last 1 / 5 / 15 min, never used again since creation;
     - the top descriptions and namespaces by count;
     - reconsidered entities per second;
     - filter checks pushed = reconsidered x caches.
   - That says how much of the fill time is spent on caches nobody queries any more, and which keys multiply.
   - It could ride along on any 4x run; it costs one table write per search start and one count per flush.
2. **Dormant caches skip reconsiders (behaviour change, switch + play test).**
   - A cache unused for N minutes stops taking `{id, 4}` entries and marks itself stale.
   - The next search that uses it first refills it ("starting entities" pass, 128 entities per fill call, as when the
     cache is new).
   - Not exact: the first search on a revived cache waits for the refill, and its filter results are computed at that
     moment, not at each reconsider.
   - This is what the stock comment asks for, without destroying anything.
   - Gain [ESTIMATE]: most of the fill time at 4x, if the probe shows most caches dormant (likely: per-quality,
     per-building, per-uri keys from finished work).
3. **Duplicate reconsiders in one fill queue (exact only with a pure filter).** A fill job runs about every other
   tick at 4x, so the same id can be queued twice before it runs. Checking it once is exact only if the Lua filter has
   no side effects and nothing between the two entries changes its answer. Small; only if the probe shows many
   duplicates.
4. **Fewer keys (Lua, per action).** Keys that differ only in a part that does not change the filter's answer would
   share one cache. That depends on each filter, and ACE owns most of them (`stonehearth_expanded_acefix` rule). Per-case work, after
   the probe names the top keys.

Not threads: the filter calls are Lua (see `mt_candidates.md`, #4).

## Probe built: `stonehearth_expanded_cacheprobe` + hook size census (2026-11-19, branch `cache-probe`)
Diagnostic only, observes only. Deploy the mod folder for the run; nothing in the game changes without it.
- **Lua mod `mods\stonehearth_expanded_cacheprobe`** (manifest info.version 3; `tools\check_manifests.ps1` ok). At the first game loop
  it wraps three methods on the `stonehearth.ai` instance:
  - `filter_from_key`: the namespace / key of each filter function;
  - `create_spatial_cache`: called by every new item search, item path finder search, nearby item search and the
    restock director; first sighting = creation, later calls = used by a new search;
  - `_call_reconsider_callbacks`: entities and reasons per flush.

  Log category `stonehearth_expanded_cacheprobe`:
  - every 60 s: `cacheprobe: min ...` (caches, new, used in the last 1 / 5 / 15 min, unused for 15 min, filters,
    reconsider flushes, entities, per second, max per flush, checks pushed = entities x caches) and
    `cacheprobe: reasons ...` (top 8);
  - every 300 s: `cacheprobe: ns ...` / `cacheprobe: desc ...` (top 15 namespaces and descriptions by cache count) and
    `cacheprobe: census ...`.

  "Used" counts new searches only. Caches made during loading, before the install, appear at their first use as
  "(before probe)".
- **Hook (`stonehearth_expanded.cpp`)**: every minute, after the existing `SpatialCacheFiller census` line, a
  `SpatialCacheFiller sizes:` line. It is read only, on the server thread, and SEH-protected. It gives:
  - fillers and distinct cache data blocks;
  - cache entries (total, max, histogram 0 / 1-99 / 100-999 / 1k-9999 / 10k+);
  - hash bucket MB;
  - an entry-node estimate (32 B each);
  - filler queue capacity MB and pending entries;
  - the top 3 caches by entries (scf ids).

  Layout from the decompile: filler +0xB8 cache, +0x50 id, +0xC8..+0xD8 / +0xE8..+0xF8 queues, +0xE0 / +0x100
  cursors; cache +0x60 data, unordered_map size at data +0x30, buckets +0x38..+0x48. Always on with the job hooks,
  like the census line it follows.
- **Offline test** `tools\luarun\tests\cacheprobe_test.lua`. It runs the real stock `ai_service.lua` against a fake
  engine, with 20,000 random ops:
  - 1,102,564 engine-visible events, identical without and with the probe, 0 probe errors;
  - the scripted counts check passes.

  Run on our `lua-5.1.5.dll` (native\lua51\build). The original game DLL does not load in this luarun build ("cannot
  load", copied with its msvcr120.dll too); this is a loader issue, not the test.
