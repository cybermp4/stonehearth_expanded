# Memory section (roadmap section 5): work log 2026-11-18

Branch `mem-section` (worktree `C:\Dev\StonehearthPerf-mem`), started while the MT A* section runs in its own session.
Every result names its run folder. Base-game numbers are in `docs\roadmap.md` section 8.

## 0. Where the memory is (leak run 20261118_012823, 200 save, 63 min, every fix on, native_heap=256)
Private bytes 8.9 GB at 63 min. Big blocks:

| What | MB at 63 min | Trend | Notes |
|---|---|---|---|
| Engine CRT heap (process heap), allocated | 3,716 | +3.6 MB/min after warm-up | HeapSummary, `mem_heaps.tsv` heap 0 |
| Engine CRT heap, committed but free | 1,041 | 500 MB at 5 min -> 1,041 MB at 62 min (~9.5 MB/min) | the largest growth item; HeapOptimizeResources every 5 min gives back 20-90 MB per call |
| Lua slab heap (server + client small blocks) | 1,527 committed / 1,231 live | flat | the gap is mostly the collector's sawtooth (pause 125 %), not fragmentation |
| GL buffers / textures (driver copies) | 299 / 472 | slow | |
| CEF UI process (separate process) | 1,718 | grows | not in the game's private bytes |

Live engine heap by owner (sampled, top items at the end):
- **A* hash-table bucket arrays: 193.5 MB** (rehash 0xB3DD20, 8 stacks; 167.5 MB under the closed-map insert in Pop 0xB47F70),
  +74 MB in the 40 min after warm-up = 40 % of all listed heap growth. -> section 1.
- Horde3D voxel geometry CPU copies ~200 MB (`re_geometry_cpu_copies.md`; freeing them needs a UI picking test).
- Network buffers 160 MB, fixed (3 x 32 MB stream buffers + 4 x 16 MB shared-memory transport).
- CachingAllocator pool chunks ~132 MB, flat.
- Game objects created by the simulation (dm store, 0x61B149 <- 0x402A30 ...) ~128 MB, flat.

Allocation volume (churn) in the 42 min after warm-up: 290 GB. Top: client std::string 46 GB (0xE534A <- 0x226640), **A* node
pool chunks 43 GB** (boost object_pool grow 0xB54940, operator new nothrow at 0xB54995/0xB549DE; chunks double from 1.8 KB
per search, all freed by ClearNodes -> 0xB37DB0), Horde3D instance copies ~43 GB (0x128B6xx), ItemFinder ~26 GB (0xB5F5xx).

## 1. A* table shrink (`astar_shrink=N`)
ClearNodes 0xB3CD40 (callers: OnExhausted 0xB4CAB0, RestartSearch 0xB4B040 after every solution, restart 0xB4BF60) frees
the entries of the closed map (pf+0x1D8) and the open-lookup map (pf+0x230) and zeroes their buckets, but keeps the bucket
arrays. So every pathfinder keeps the array of its largest search ever, and every later ClearNodes walks the whole array.
Map layout (ctor 0xB36E20, rehash 0xB3DD20, policy 0x2D2510): +0x08 buckets, +0x10 count (1 = the static empty bucket
0x23F3360, never freed), +0x18 size, +0x20 max load 1.0, +0x24 growth 2.0, +0x28 next_resize (u32), +0x30 allocator.
Fix: post-hook ClearNodes; a map with more than N buckets goes back to exactly the constructed state (array freed with
the map's own allocator 0x1551AA0, size count*8+8 like the rehash; buckets = static bucket; count 1; next_resize 0).
Layout checks before touching anything (empty, sentinel -1 after the last bucket, first bucket 0), else counted and skipped.
Log: per minute, shrinks + MB freed per map, bucket-count histogram at ClearNodes, closed-map shrinks by caller and
"busy" (the search used >= 1/4 of the array: will regrow) vs "stale" (left over from an earlier bigger search).

Run 20261118_065440 (200 save, 15 min, all fixes + `astar_shrink=8192`, `native_heap=256`, `heap_census=7`; 16.7 t/s with
the profiler on, 0 asserts): 630k ClearNodes in 15 min (~700/s), 1,565 closed maps shrunk (181 MB released over the run),
0 layout refusals, open-lookup maps never above 1K buckets. All shrunk maps were "busy" (the search that just ended used
>= 1/4 of the array; 94 % came from OnExhausted), so those pathfinders grow them right back. Live under the rehash
(sampled): 85 MB at 12-16 min vs 64-104 MB in the leak run at the same minutes -> no clear saving at this threshold.
Bucket counts seen at ClearNodes: 1 / <1K / <8K / <64K = 217k / 217k / 195k / 1.6k, i.e. the live memory is mostly
8-64 KB arrays, which come from the CachingAllocator's exact-size big-block cache (never returned to the CRT; blocks
>= 64 KB bypass it with `calloc_big_kb=64`). Shrinking those only moves them into that cache.

Run 20261118_072707 (200 save, 15 min, `astar_shrink=1024` + `pool_cache_kb=8192`, profiler size-filtered to 256 B - 1 KB,
`heap_census=7`; 16.78 t/s, 0 asserts, 0 layout refusals): 600k ClearNodes, 78.6k closed maps shrunk (2.58 GB released
and regrown over the run). The CachingAllocator big-block caches hold only ~23 MB of free blocks the whole time (census:
<1K 1 MB, <4K 3-4 MB, <16K 7-8 MB, <64K 11-12 MB), so the shrunk arrays are reused there, not piled up. Against run
065440 (shrink > 8192) at the same minutes: process heap allocated 3,560 -> 3,451 MB at 16 min (-109 MB; run-to-run noise
of that number ~+-45 MB), committed 4,148 -> 4,075 MB, private 8,213 -> 8,105 MB at 16 min. t/s 16.70 -> 16.78 (noise),
A* ms/tick 18.82 -> 19.74 (+5 %, needs an in-run A/B). The leak run's bucket arrays kept growing to 194 MB at 62 min, so
the saving should grow with play time.

**Clean "on" run (user's choice over an A/B): run 20261118_080055 `memon_200`** (200 save, 15 min, every current default +
`astar_shrink=1024` only, no profilers) vs `best_200` (run 20261118_040916, same settings without it):

| | base game | best_200 | memon_200 (shrink on) |
|---|---|---|---|
| ticks/s | 12.71 | 16.52 | **16.83** |
| server busy ms/tick | | 58.8 | 57.6 |
| frames > 66 ms | 16.1 % | 7.6 % | 6.1 % |
| Lua updates >= 100 ms | 202 | 226 | 212 |
| A* direct ms/tick | | 18.65 | 19.96 |
| private MB at 6 / 10 / 14 / 18 min | | 7,600 / 7,926 / 8,197 / 8,258 | 7,609 / 7,849 / 8,035 / **8,100** |
| asserts | | 0 | 0 |

Memory: equal until minute 6, then **-63 -> -162 MB** (14-18 min), growing with play time as the arrays would have grown.
Speed: no loss (ticks/s and stutters within run-to-run noise, slightly better); A* direct time +7 % is inside the noise of
separate runs and the server as a whole was not busier.

## 2. Process-heap free space (`heap_census=N`, diagnostic)
Every N minutes HeapWalk over the process heap (holds the heap lock: the game stalls; diagnostic runs only): free and busy
blocks by size class, whole free pages (what a decommit could return at most), uncommitted ranges. Purpose: tell big free
blocks (decommit / HeapOptimize can return them) from many small holes (fragmentation: needs dedicated heaps or pools for
the churning types, e.g. the A* node pool chunks above).

Run 20261118_065440 (same run as above), process heap at 7 and 14 min (walk 568 / 658 ms, 15.6 / 16.5 M entries):

| | 7 min | 14 min |
|---|---|---|
| regions committed | 3,160 MB | 3,464 MB |
| free inside | 299 MB | 379 MB |
| of which whole free pages (what a decommit could return) | 44 MB | 49 MB |
| per-block header overhead | 197 MB | 208 MB |
| free < 256 B | 107 MB (2.07 M blocks) | 105 MB (1.86 M) |
| free 256 B - 1 KB | 104 MB (249 k) | **167 MB (376 k)** |
| free 1-4 KB / 4-16 KB | 26 / 27 MB | 37 / 35 MB |
| free 16 KB - 1 MB | 35 MB | 35 MB |
| busy < 256 B / 256 B - 1 KB | 791 / 774 MB (11.5 M / 1.58 M blocks) | 846 / 820 MB |

So the free space that grows (~11 MB/min) is small holes, almost all 256 B - 1 KB, between 14 M live small blocks; only
~50 MB could ever be decommitted (HeapOptimizeResources already returns 20-90 MB per call). The medium range
(16 KB - 1 MB) is not fragmented. The headers alone cost ~200 MB (13-14 M blocks). What would help: a header-less
small-block allocator for the engine's 256 B - 1 KB churners (find them by stack), not decommit tricks. `eng_alloc=1`
(all of the engine on mimalloc) was measured "not better" on 2026-11-16; worth re-checking with this census and the
current fixes, or route only the worst small-block churners.

Run 20261118_072707 repeats it (7 min: free 239 MB / 26 MB whole pages / headers 194 MB; 14 min: free 364 MB, of which
256 B - 1 KB 94 -> 159 MB) and adds the size-filtered profiler (`native_heap=64,native_heap_min=256,native_heap_max=1024`,
new switches; ranking: `tools\small_churn.ps1`; run-vs-run memory: `tools\mem_compare.ps1`). 256 B - 1 KB blocks, minutes 5-17:
- Live at the end (~800 MB, matches the census): game objects from the simulation's factories `FUN_18061b130` and siblings
  (`61af80`, `61afe0`, `61b160`, `61acb0`; dm object creation from the store, 0x402A30 ...) ~254 MB, flat; Lua-called engine
  objects `FUN_180f0edf0` / `f0ebe0` ~154 MB; AI execution units (`execution_frame ... 0x1014bc0`) 74 MB; dm store tracer
  per-object sparse maps (`dm_store_unknown_tracer_type_*+0x4BD`, six tracer types) ~99 MB; dm store registry rehash copies
  (`FUN_18042eb00`) 38 MB.
- Churn (allocated in the window, live ~0): movement helpers translating regions (`FUN_1802ec7a0 < translated <
  FUN_180696c70`) 2.5 GB, Horde3D instance copies (`FUN_18128b5f0` / `b690`) 1.7 GB, sensor tracker (`683c50`) 0.7 GB,
  csg region merge (`2fcc30`) 0.5 GB, add_unique_cube 0.4 GB, nav grid / topology 0.3 GB.
So the size class that fragments holds long-lived game objects next to short-lived temporaries from the same few call
sites. Fix direction (a project, not done here): give one side its own allocator so the two stop interleaving - e.g.
route the temporaries' call sites (operator new call patches, as for the pool cache) into a slab heap with a range-check
free (lua_slab.h style, with a lock), or the long-lived factories into one. Client dm stores (2 and 3) are not pruned by
the trace fix (server only): ~87k expired trace entries at 18 min (~15-20 MB) - a client-thread prune is a small,
separate follow-up.

## 4. Engine JSON file cache (`json_cache=1` census, `2` = + eviction; `native\hook\json_cache.h`)
Lead from the building-templates chat (2026-11-18): the resource manager keeps every JSON file it ever parsed, ~180-210 MB
live in a 105-hearthling run (20261116_193431), never freed. libjson parses lazily, but a Lua `load_json` converts the whole
file, so the full tree stays in the cache (and radiant.resources.load_json also keeps the converted Lua table).
RE (named decompile + disassembly):
- rm+0x518 = sparse hash map std::string path -> shared_ptr<JSONNode>, mutex rm+0x450 (lock thunk `0x2450`, unlock thunk
  `0x38974`, both return 0 on success). Find `0x73BB50`: FNV-1a hash, quadratic probe; map+0x50 / +0x58 = group array begin /
  end, map+0x60 = bucket count; group 0x18 = {values*, u32 occupied, u32 deleted}, 32 buckets per group, value index =
  popcount(occupied & (bit-1)); value 0x30 = std::string key + shared_ptr (+0x20 ptr, +0x28 control block).
- Get-or-load `0x723D40(rm, path)` (called with the mutex held, e.g. by LookupJson `0x723C80`, which calls a std::function with
  the node under the lock): find by the requested path; on a miss resolve the canonical path (`0x70FD10`, the disk-checking
  canonicalization from `cpu_candidates.md`), find again, else read + parse (`0x71ED20`) and insert.
- remove_from_json_cache `0x72AC40(rm, path)`: lock, erase(path) and erase(canonical) through erase-by-key `0x73B040(map,
  key)`, unlock. The game itself exposes it to Lua (`0xCF69B0`), so removing entries while the game runs is a supported path.
Census (`json_cache=1`): the get-or-load hook records the last request time and count per path; once a minute, at the server
frame start, under the cache mutex (engine lock thunk), walk the map: keys, distinct trees, trees only the cache holds
(use count == number of its keys), trees by time since their last request.
Eviction (`json_cache=2`, `json_cache_evict_min=N`, default 10): trees only the cache holds and not requested for N minutes
lose all their keys through the engine's own erase-by-key, still under the mutex, using our own copies of the key strings (no
path resolution, no disk access); the shared_ptr release frees the tree. A later request just re-reads and re-parses the
file: counted as "re-read after eviction" (the price). Risk: engine code that keeps a raw JSONNode pointer beyond the lookup
lock would see a freed tree; everything found so far either copies inside the locked callback or holds its own shared_ptr.
Status: written and wired into the hook on branch mem-section (off by default); compile + first census run pending.

## 3. A* node pool chunk cache (`pool_cache_kb=N`, experiment)
Every search's node pool (pf+0x2E8, boost::object_pool, element 0x38) is replaced by ClearNodes: the old pool's teardown
0xB37DB0 releases the nodes' Subspace shared_ptrs and frees every chunk with operator delete (call at 0xB37E99); the new
pool grows again from 32 nodes (grow 0xB54940, operator new(nothrow) at 0xB54995 / 0xB549DE, size = 56 * next_size + 16,
doubling: 1,808 B, 3,600 B, ... 917,520 B, 1,835,024 B). 43 GB of churn in 42 min: chunks of 16 KB - 508 KB go through the
NT heap backend (fragmentation candidates), >= 508 KB through VirtualAlloc (page faults on every big search).
Fix (call-site patches, not prologue hooks): the two grow calls go to `pc_alloc` (exact-size hit from the cache, else the
engine's own operator new(nothrow)); the teardown free goes through a 7-byte stub (`lea rdx,[rbp+10h]; sub rdx,rcx`: the
block size, since rbp = block - 0x10 + size there; the surrounding bytes are checked) to `pc_free`, which keeps chunks of
<= 2 MB, at most 2 per size, N KB in all, and frees the rest. Every cached block is an ordinary engine CRT block, so a
chunk handed to any other pool that shares the grow function can still be freed normally. Cost: at most N KB held.

Status: compiled (07:13), not yet run. Note: the heap census shows the 16 KB - 1 MB range is NOT where the heap
fragments, so this cache is a CPU experiment (no page faults / NT backend work per search), not a memory fix.
