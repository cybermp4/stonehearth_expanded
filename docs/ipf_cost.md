# Item finding cost ("ipf" / "filter_cache_cb" in the perf bar) - 2026-11-18, first pass

Roadmap item "ipf (5 %) and filter_cache_cb (3.8 %)". Offline only; no game run for this page.

## What the existing runs say (200 save, current builds)
Job phase, per tick, measure window (t_s >= 85; hook `jobs_timeline.tsv`):
| job | jb8_200 (164606) | pathprobe_200 (210459) | final_speed_200 (123634) |
|---|---|---|---|
| `ItemFinder::Work` (= bench `itemfinder_ms/t`) | **2.58 ms** | **2.62 ms** | 3.05 ms |
| `SpatialCacheFiller::Work` | 0.90 | 0.84 | 0.91 |
| `ItemPathFinder::Work` | 0.43 | 0.41 | 0.46 |
| `ItemFilterFinder::Work` | 0.01 | 0.01 | 0.01 |
| (for scale) `AStarPathFinder::Work` / whole job phase | 17.4 / 22.2 | 15.6 / 20.4 | 18.7 / 24.0 |
So item finding is ~3.9 ms per tick in the job phase, two thirds of it `ItemFinder::Work`. `ItemPathFinder` (the ipf
proper) is small now: 5.9 % of the server thread in the 11-17 profile (ours_prof_200, before ipf_lease_index and the
pathfinder fixes) vs ~0.4 ms per tick today.

Lua update phase (Lua sampler of jb8_200, 15.2 ms per tick in all): item search set-up / tear-down ~1.4 ms per tick
(`item_finder.lua:11` find_reachable_entity_type 0.38, ACE find_best start_thinking / delayed start 0.22,
`item_search.lua` __init / _start_item_finder / add_*_cb / remove_* / destroy ~0.45, `ipf_search.lua` __init /
add_solved_cb 0.06, `ai_service` filter_from_key / fast_call_filter_fn / create_spatial_cache 0.14, freta
start_thinking 0.06). The sampler charges a whole ~400 us interval to the running line, so line-level numbers are
coarse (trivial lines get hundreds of ms); the per-function totals are usable.

## How the engine side is built (decompile)
- `ItemFinder::Work` (`B7D7D0`, from `_radiant.sim.create_item_finder`, used by the `stonehearth:item_finder`
  component: ACE chunk finder, find_reachable_entity_type_anywhere, find_best_reachable_entity_by_type, ...): builds
  the candidate list (`B9A3B0`), and in its candidate loop calls the found callback (std::function at +0xD0, the Lua
  `item_search.lua` found(), which runs `can_acquire_ai_lease` and the AI's own found callbacks: ACE find_best
  `consider` / rating_fn, freta, the chunk finder, `set_think_output`), then queries the spatial cache with growing
  radii (`B83480`) and calls the exhausted callback (+0x150). So **AI think code runs inside the "itemfinder" time**.
- `SpatialCacheFiller::Work` (`B34050`) fills the per-filter spatial caches; the Lua filter functions are called
  through `FilterResultCache::consider_entity` (`B8A700`) - that is the `filter_cache_cb` time.
- `ItemPathFinder::Work` (`B5CC90`): the ipf proper (pathfinder_component `_find_path_to_entity_type_ipf`), filtering
  via `ipf_filtering` (`E90A90` -> `B87600`).
In the 11-17 profile (stale for ItemPathFinder): ItemFinder::Work 2.78 % incl, of which candidate building
`B9A3B0` 1.54 %, `B76FD0` 1.53 %, `itf_encountered_dest_ref` 1.38 %, `topology_set_reconsidering_rejected_item`
1.12 % (overlapping); the split between engine C++ and the Lua callbacks inside it is not in that data (the profile
only keeps top-150 leaf/caller pairs; `lua_callbacks.tsv` only covers the trace and timer phases).

## Run needed to split it (and rank exact cuts)
200 save, 15 min, current main, `native_prof=3`, named with `tools\native_prof_names.ps1` and `tools\lua_prof_names.ps1`.
Read: incl of `ItemFinder::vfunc_2 B7D7D0`, `SpatialCacheFiller::vfunc_2 B34050`, `ItemPathFinder::vfunc_2 B5CC90`,
`FilterResultCache::consider_entity B8A700`, `spatial_cache_query B83480`, `B9A3B0`, `B76FD0`, `B77F40`, `B9A500`, and
the luabind pcall `10D6240` / Lua leaf samples in their pairs. If the hook owner can add it cheaply: a timer around the
two Lua call sites (ItemFinder's found callback +0xD0 call, FilterResultCache's filter call) would give the Lua share
directly.

## Second pass: run 20261118_222539 (prof_200: 200 save, 15 min, native_prof=3, 18.97 t/s)
Hook job timers of the same run, per tick: A* 15.66 ms, ItemFinder 2.78, SpatialCacheFiller 0.92, ItemPathFinder 0.41.
**These timers are exclusive** (stonehearth_expanded.cpp "job Work() hooks (exclusive time per job type)": a job's nested job
calls are subtracted from it). Profile (% of server-thread samples; 1 % ~ 0.53 ms per tick here):
| what | profile incl | ~ms per tick | note |
|---|---|---|---|
| `ItemPathFinder::Work` `B5CC90` (the ipf) | **11.85 %** | **~6** | exclusive only 0.41 ms: the rest is **A* searches nested inside item path finders** (booked as AStarPathFinder in jobs_timeline, ~1/3 of all A* time on this save) |
| `ItemFinder::Work` `B7D7D0` | 3.67 % | 2.8 (timer) | of it the Lua found callback (`EA7340`, the set_found_cb lambda: item_search found() -> lease check -> ACE consider / rating / set_think_output) 1.04 % = **~28 %, ~0.8 ms**; engine rest ~2 ms (spatial-cache radius queries `B83480` 2.46 % shared, `B76FD0` 1.62 %, `itf_encountered_dest_ref` 1.42 %) |
| filter evaluation `ipf_filtering` `E90A90` -> `B87600` -> `B86AB0` | 1.46-1.50 % | ~0.8 | the Lua filters through the result cache (`filter_cache_cb`) |
| `SpatialCacheFiller::Work` `B34050` | 2.09 % | 0.9 (timer) | |
| (Lua update phase: search set-up / tear-down, sampler) | | ~1.4 | first pass |
So the "ipf" bar is mostly pathfinding: the item path finder's nested A* (~6 ms per tick) dwarfs the item finder
(~2.8) and the filters (~0.8). Item path finders are made per hearthling and start cell
(`pathfinder_component.lua:_get_item_path_finder`, keyed by `location:to_int()`) by `find_path_to_entity_type` /
`find_path_to_storage_containing_entity_type`, and destroyed with their last search (`_reap_dead_item_path_finders`):
the same "search from where the hearthling stands, thrown away when it stops thinking" pattern as the find_path
searches in astar_cancel_probe.md. Nested A* restarts / exhaustion are covered by re_astar_waste.md (A* chat).

Ranking of exact cuts now: (1) the nested A* inside item path finders is A* work: any exact A* speed-up applies to
it, and an ipf-specific waste (e.g. restarting nested searches when the query radius grows, "increasing radius for
query") is for the A* chat to check against re_astar_waste.md; (2) ItemFinder's engine part (~2 ms) needs a decompile
study of its per-slice radius loop before anything can be called exact; (3) Lua filters (~0.8 ms) and Lua set-up
(~1.4 ms, spread over many lines; ~0.1 ms realistic from cheaper keys) are small. No exact cut above ~0.1 ms is ready
on the Lua side.

## ItemFinder::Work per slice (decompile study, 2026-11-18)
One `Work` call (`B7D7D0`) does, in order:
1. If candidates are pending (+0x178, e.g. after "waking to process dst changes" `B77300`): rebuild them (`B9A3B0`
   from +0x90) and call the found callback (+0xD0, the Lua item_search found()) per candidate until one is taken.
2. Look up the source entity's location and its topology region (`FUN_1806262c0`, `ACA350`, `ACA820`), set up three
   std::function lambdas and two `sparse_hash_set`s + vectors (allocated each call, freed at the end, `B5E4E0` /
   `B5F120` / `797AF0`).
3. `spatial_cache_query_issuing_query_with_radii` (`B83480`): **grows the ring by 20 cells per call** (inner radius
   := outer, outer += 20, capped at max distance) and queries the spatial cache's quadtree only for that ring
   (`quadtree_starting_query_at B81B40`). Nothing is queried twice: the search is incremental across slices.
4. Per ring result (lambda `731A0E` -> `B76FD0`): entity records into a vector (+0x1A8), sorted by distance if
   should_sort (`B754B0`; ACE find_best passes false), then `itf_encountered_dest_ref` (`B77F40`) per record in
   order: a destination check (`B998C0`) and the Lua found callback (+0xD8 there = +0xD0 in Work) until one returns
   true. Existing candidates are re-offered through `itf_reappraising_existing` (`B776A0`, lambda `F4ED03`, the Lua
   reappraise callback).
5. When the ring reaches the max distance: the exhausted callback (+0x150).

Share of `ItemFinder::Work` in prof_200 (3.67 % incl = 2.78 ms per tick by the timer): Lua found callback `EA7340`
**28 %**; `itf_encountered_dest_ref` without it ~10 %; `B76FD0` records / sort ~5 %; the ring query outside
`B76FD0` at most ~23 % (`B83480` is shared with ItemPathFinder); **~1/3 not attributable** to any function above the
profile's 0.74 % cut: the per-call set-up of step 2 (location / topology lookup, container allocation and free,
lambdas), pending re-checks, logging-level checks.

**Exact cut: none in the search itself** - each slice handles a new ring, in distance order, and stops at the first
accepted candidate exactly as stock. The only repeated work is the per-call set-up (step 2). Exact options there,
both hook-level C++: keep the two hash sets / vectors per finder instead of allocating them per call (no behaviour
change), and cache the source's topology lookup per finder until topology changes (exact only with a correct
invalidation). Both together are bounded by the unattributed ~1/3 (< ~0.9 ms per tick) and are probably much less;
a counter of `ItemFinder::Work` calls per tick and us per call (like the A* "Work calls" line in hook.log) would say
whether the set-up matters before anyone builds them. Framing (memory chat): the job phase is deadline-bound on the
200 save, so job-phase savings become more A* work rather than ticks at speed 1; they show at fast-forward, bigger
colonies and spike frames.

## Exact-cut candidates (first pass)
1. If the found callbacks dominate `ItemFinder::Work`: what they do per candidate (lease check, ACE find_best rating
   and re-selection, think-output churn). Lease and rating answers depend on live state, so exact savings there are
   about repeated identical work within one pass, not caching across passes.
2. `item_finder.lua:17` builds a string key per call (`tostring(location)` through luabind `__tostring` plus five
   concatenations); a cheaper equivalent key is exact but worth ~0.05-0.1 ms per tick at most.
3. Searches are keyed by the exact start cell, so they are rarely shared between hearthlings; nothing exact to gain
   there.
