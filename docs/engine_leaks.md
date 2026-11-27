# Engine memory leaks (game process) — 2026-11-16

Benchmark save 1794837264619 (105+ hearthlings, ACE), idle colony at speed 1, json_fix on, UI trace.js fix mod deployed.

## Tools
- Hook `mem_breakdown=1` (default) → `mem_timeline.tsv` every 10 s: process private/working set, VirtualQuery by type and by
  reservation size, Lua heaps (server/client via `lua_gc(COUNT)` on their own threads), CachingAllocator instances.
- Hook `native_heap=<KB>` → sampling profiler on the engine's IAT HeapAlloc/HeapReAlloc/HeapFree (engine = static CRT,
  all malloc/new end there): Poisson sampling by bytes, live sampled blocks keep their allocation stack →
  `native_heap_snapshots.tsv` + `native_heap_stacks.tsv`; `tools\native_heap_report.ps1` resolves frames to Ghidra names
  and ranks stacks by live-bytes growth.
- Live inspection without hooks: ReadProcessMemory scripts (scratch) walking the dm stores' trace structures.
- Hook `trace_registry=1|2` (+ `trace_prune_after=<s>`) → `trace_registry.tsv`: census / prune of dm trace structures.

## Where the memory is (105 hearthlings, after load) [CONFIRMED by measurement]
- Process private ≈ 7.3 GB right after load → +46 MB/min idle (7.5 → 8.75 GB in 26.6 min, run `20261116_131417`).
- Engine heap allocations (sampled) 5.3 → 6.15 GB in the same window = **+31 MB/min** (≈ 2/3 of the growth).
- Lua: server 0.95–1.3 GB, client ~0.4 GB, flat → **not leaking**. Lua memory comes from the engine's Lua allocator
  (FUN_180e2bfd0: spin-locked, size-class pools = boost-pool-like FUN_18062fda0) which never returns pool chunks:
  ~1.3–2.4 GB of pools sized for Lua's peak.
- CachingAllocator: 60–115 MB, flat.
- Growth by subsystem (25.6 min, `nh_categorize`): dm trace creation **373 MB (52 %)**, SpatialCacheFiller job 109 MB
  (quadtree / unordered_map growth), Lua allocator pools 55 MB, FilterResultCache 54 MB, om::Effect 18.5 MB, rest small.

## Leak #1: dead dm traces kept alive by weak_ptrs [CONFIRMED live]
- Every dm trace is allocated with `make_shared` (one block = control block + trace object; e.g.
  `_Ref_count_obj<BoxedTraceBuffered<Boxed<Region3>>>`), so its memory is freed only when the LAST weak_ptr goes away.
- Two structures keep weak_ptrs per traced object:
  1. the store's per-object registry `store+0x11c8` = sparse_hash_map<ObjectId, shared_ptr<fixed_vector<weak_ptr<Trace>,2>>>,
     filled by every trace creator (110+ template copies, e.g. FUN_18039e3c0), cleaned ONLY when that object's traces fire
     (FUN_1803738e0 swap-removes expired entries);
  2. each `TracerBuffered` (one per trace category) keeps per object a `TraceBufferedList` {u8 which, vector<weak_ptr> ×2}
     (FUN_1804fed90 push), cleaned only when that object changes and the tracer is flushed (Lua `TracerBufferedWrapper::flush`).
- Objects that rarely change but get traces created and destroyed over and over (ItemFinder jobs, `Entity::trace_player_id`
  from Lua, …) therefore accumulate expired entries forever, each pinning a whole trace block.
- Live numbers, server store (store[1]; client stores 2/3 are healthy at ~8 % expired):
  - registry: 837,376 entries, **721,742 expired (86 %)**, +~55k expired/min, one object with 29,256 entries (t = 785 s);
  - buffered tracer category 1: 126k entries, 125k expired; category 5: 164k, 155k expired; +~17k/min together.
- Engine bug (vanilla code path) → affects every Stonehearth game; grows with population and job activity.
- Fix (hook, `trace_registry=2`): on the server thread at frame start (outside any trace fire / flush), every 10 s remove
  expired weak_ptrs from the server store's registry and buffered lists and drop their weak reference (`_Delete_this` when it
  was the last) — exactly what the engine itself does for objects that fire. Census once a minute for all stores.
- Test 1 (buffered lists only, run `20261116_140902`): entries removed (~3–4k / 10 s) but almost no blocks freed (0–100 per
  pass) → the registry still referenced them → confirms both structures must be pruned.
- Test 2 (registry + buffered lists, run `20261116_142556`, prune from 840 s): every 10 s pass frees 10–17k trace blocks
  (blocks_freed = pruned for the registry: it held the last weak ref); server registry 837k → ~125k entries and stays there;
  pass cost ~5 ms per 10 s on the server thread. 0 asserts, 0 crashes, 18.41 ticks/s (baseline run 18.30).

| growth rate (same save, idle, 30-min runs) | baseline `131417` 970–1995 s | fix `142556` 968–2074 s | change |
|---|---|---|---|
| engine heap allocations (sampled) | +27.8 MB/min | **+11.0 MB/min** | −60 % |
| process private bytes | +37.5 MB/min | **+23.1 MB/min** | −38 % |
| trace-creation stacks | +14.6 MB/min | +0.2 MB/min | −99 % |
| live trace memory at the end | 648 MB | 224 MB | −424 MB |

  (Before the fix switched on, both runs grew alike: +35 / +39 MB/min engine heap, +59 / +56 MB/min private.)
- Test 3 (fix ON from the start, run `20261116_150225`): 407–1000 s +18.3 MB/min engine heap / +37.1 private (no-fix runs in
  the same window: +35–39 / +56–59); 1010–2003 s +12.1 / +23.7 (baseline +27.8 / +37.5). 18.28 ticks/s, 0 asserts → reproducible.
- Who churns traces (25 min, trace-creation stacks by caller): Lua AI (FUN_1810c51a0 path, ~130 MB), ItemFinder destinations
  (FUN_180b998c0 / FUN_180b9b570, ~170 MB), `Entity::trace_player_id` from Lua (~48 MB), PathFinderEntityDst (~30 MB) —
  ≈1,000 traces created+destroyed per second; normal game behaviour, the bug is only the missing cleanup.

## dm object census (tools\dm_object_census.ps1 + dm_census_diff.ps1, ReadProcessMemory, store+0x10c0 object map)
- Server store ≈ 1.22 M dm objects (store 2 = the host's client mirror, same size; store 3 ≈ 275k): Boxed<string> 329k,
  Boxed<int> 160k, Boxed<bool> 114k, DataStore 88k, Entity 20k, Mob 19k, …
- 12 minutes idle: total −5.6k → **no general object leak**. Effect objects swing (1,174 → 1,662 → 1,185 within minutes);
  top live effects are persistent glows / door states / idle animations (talisman_glow 144, treasure_glow 82, ACE soulfire 68).

## Leak #2: permanent spatial caches from fresh filter closures (ACE restock director) [CONFIRMED live]
- Vanilla `ai_service.lua` AiService:create_spatial_cache: one native SpatialCache per filter FUNCTION (identity key,
  strong rawset table), never destroyed — and the 1.1 engine has NO destroy_spatial_cache binding at all. Each native
  cache owns a SpatialCacheFiller job that processes entity changes every tick forever.
- Hook census (SpatialCacheFiller instances seen / active in the last minute, run `20261116_161055`): 293 → 552 (5 min)
  → 1,256 (16 min), all active, +44–74 per minute.
- Hook log of every native create (`sc_log=1` → spatial_caches.tsv with description + Lua stack, run `20261116_162944`),
  3.2 min: 425 creations — 199 "NearbyItemSearch" ← ACE restock_director.lua:806 (fresh `best_filter_fn` closure per
  restock errand, line 782) = the unbounded source; 102 "finding periodic interaction entities" (ACE, filter_from_key
  keyed per user_id → one cache per hearthling, bounded); the rest are small, memoized vanilla/ACE filters.
- Explains the SpatialCacheFiller memory growth (~4 MB/min). CPU: SpatialCacheFiller::Work stayed at ~2.0–2.5 ms/tick
  over run `161055` while fillers grew 293 → 1,256 → mainly a memory leak (no measurable CPU growth in 16 min).
- Fix: ACE-side (cannot destroy caches from Lua; engine-side destruction would need a new native API) →
  `patches\ace_restock_spatial_cache_leak.txt` (pass the memoized storage filter, check priority directly in
  NearbyItemSearch:_add_result). Not applied — the user tests without ACE patches and forwards them to the AOC dev.

## Lua allocator fragmentation (~1 GB retained) [CONFIRMED by code; fix designed, not implemented]
- All Lua states share ONE global allocator: `lua_newstate(FUN_180e2c150, …)`; FUN_180e2c150 ignores its ud and calls
  FUN_180e2bfd0(DAT_183961a30 = lazily created singleton, ptr, osize, nsize) (spin-locked).
- Small blocks (< 0x200 bytes): one free list PER EXACT BYTE SIZE (ud+0x48 table, counters ud+0x1068), chunks from a
  boost-pool-like grower (FUN_18062fda0, doubling next_size), never returned. A freed 37-byte block can only be reused by
  another 37-byte request → every size class grows to its own peak. Large blocks: log2 classes (FUN_180e34b60, ≤ 0x20).
- Measured: pools ≈ 2.4 GB live in the engine heap vs Lua's own count ≈ 1.4 GB (server 1.0 + client 0.4) → ~1 GB is free
  memory stuck in the wrong size classes. Pool growth continues at ~2 MB/min idle.
- Fix design: round small sizes up to 16-byte classes (511 classes → 32) in a hook on FUN_180e2bfd0 for alloc, realloc
  AND free. Must be active before the FIRST Lua allocation (the singleton already holds exact-size blocks when the
  injector attaches 3 s after launch; freeing those with a rounded size would corrupt the pools). Needs: injector
  `--launch` with CREATE_SUSPENDED → inject → ResumeThread (early injection), verify hook init works that early, and check
  `lua_setalloc2f(L, LAB_180050303, …)` (second allocator path, enabled when script_host+0x260 is set).

### Fix implemented: slab heap for Lua small blocks (`lua_alloc=1`, 2 = + checked frees) [CONFIRMED in game]
- Design changed from "16-byte rounding" (needed early injection) to a replacement allocator that works with late
  injection: `native\hook\lua_slab.h`. The hook replaces the whole locked frealloc FUN_180e2bfd0 (same TBB spin byte
  engine+0x396192A, same ud+0x28/+0x30 accounting); blocks <= 512 B come from 64 KB slabs in one reserved 64 GB range
  (64 classes = the engine's 8-byte block sizes); a slab that becomes empty goes to a shared empty list (reusable by any
  size), empty slabs beyond 128 MB (`lua_alloc_keep_mb`) are decommitted every 10 s outside the lock. Anything not in
  the range (pre-hook blocks, > 512 B) is forwarded to the engine's unlocked inner alloc 0xE29680 / free 0xE29F60 with
  the exact size, as before.
- In practice the hook is installed before the FIRST Lua allocation (the allocator singleton engine+0x3961A30 is still
  NULL 3 s after launch), so no block ever lands in the old pools. NOT always (2026-11-20): with mh_early the install
  came ~3.2 s after start, when the engine sometimes starts Lua; see "Start-up race" below. It now installs right after
  the mh_early injection (~0.3 s).
- Offline stress test `native\test\lua_slab_test.cpp` (random alloc/free/realloc with content checks, pre-hook blocks,
  cross-thread frees, trimming thread, range exhaustion): all pass, ~12 ns per alloc/free incl. lock.
- Smoke run `20261116_184810` (checked frees, 8 min): 0 bad frees, 0 size mismatches, 0 fallbacks, 0 asserts;
  after load: slab live ~1.0 GB, committed 1.36 GB (flat), 0.3 GB decommitted.
  Private bytes at t = 480 s: **6,995 MB vs 7,502 / 7,546 MB** in the two matched no-profiler runs (161055, 162944)
  -> about **-530 MB**; working set 5,818 vs 6,339 / 6,390 MB.
- Committed vs live (1.36 vs ~1.0 GB) is the Lua GC sawtooth (server Lua heap swings 0.85 -> 1.27 GB between
  collections), not fragmentation: an offline GC-like workload gave the same 1.40x for "fill fullest slab first"
  and for 16/32 KB slabs (1.38x) -> kept the simple design.
- Speed: smoke run 17.24 ticks/s with checked frees (other runs 18.1-18.4, run-to-run noise +-5 %) -> needs a proper
  A/B in unchecked mode before it is made a default.

### Start-up race of the large-block heap (`lua_alloc_heap=1`; play-test note 15, fixed 2026-11-20, branch lua-alloc-race)
- Symptom: 4 of 6 quick relaunches 17:53-17:58 died ~3.3 s after start (WER 0xc0000005, 0xc0000374 heap corruption,
  one hang); dumps `%LOCALAPPDATA%\CrashDumps\Stonehearth.exe.23124 / 45248 / 23048.dmp`. The faulting stacks run
  lua-5.1.5.dll -> stonehearth_expanded.dll +0x4CF29 / +0x4D057 = right after `HeapFree` in hk_lua_realloc's large-block path.
- Cause: `lua_alloc_install` read the allocator singleton (unlocked), saw NULL ("no Lua block yet"), created the private
  large-block heap and only then patched Realloc 0xE2BFD0, ~3.2 s after start with mh_early (after its 3 s wait). The
  engine creates the singleton outside its spin lock (thread-safe static in 0xE2C150) and starts Lua at about that
  time; a block allocated in that window through the original Realloc came from the engine heap and was later
  `HeapFree`d into the private heap. (Every non-slab free went there, so a pre-hook SMALL block could hit it too.)
- Fix (`stonehearth_expanded.cpp` `lua_alloc_install(eng, early)`, `lua_slab.h` namespace `llarge`):
  1. With mh_early the allocator installs right after the injection, next to the mod hash hooks, before the 3 s wait
     (~0.25-0.31 s after start in 22 starts): no Lua state can exist yet. Logged "lua allocator: EARLY install, N ms".
  2. A late install (mh_early off / no mod hash cache) decides and patches under the engine's allocator lock and
     NEVER uses the private heap (a thread can already be inside the original Realloc before its lock): large blocks
     stay on the engine's inner alloc / free. Logged "LATE install" + "large-block heap NOT used (late install ...)".
  3. Second guard on the free path: every private block carries a 16-byte header {kTag ^ address, size}; only a block
     with its tag goes back to the private heap, anything else to the engine's own free (counted:
     summary.txt `lua_large_foreign_frees`, hook.log WARNING if > 0). The tag is read under SEH (the 16 bytes before a
     foreign pointer need not be mapped). Chosen over a pointer-range check because a growable Win32 heap has no single
     range; costs 16 bytes per large block. Decision helper `llarge::use_private_heap(on, early, singleton)`.
- Offline test `native\test\lua_alloc_race_test.cpp` (the hook's exact routing on lua_slab.h + llarge; fake engine
  allocator with size headers): decision table; pre-detour engine blocks (24 B .. 2 MB) freed and reallocated through
  the detour all reach the engine's free with the right size, private heap valid and empty; 400k-op random stress with
  3,000 pre-detour blocks, content checked; tag read on a pointer after an unmapped page, look-alike tags rejected.
  ALL PASSED. Negative control (`/DOLD_ROUTING`, the routing before the fix): dies with 0xC0000374, as in game.
- In game (worktree build = main 638c66b + fix): 22 back-to-back title-screen starts (`tools\startup_stress.ps1`):
  22 alive, 22 EARLY installs (254-308 ms), private heap with tags, 0 untagged frees, 0 WER reports; 2 starts with
  mh_early=0: LATE install at 3.26 / 3.28 s, private heap not used, alive.
- 15-min 1x bench_run on the 200 save, `luarace_200` (run 20261120_183228) vs `rifval_200` (20261120_115946):
  19.12 vs 19.08 ticks/s, frames > 66 ms 2.9 vs 3.0 %, Lua updates >= 100 ms 102 vs 132, 0 asserts; private
  7,862 / 8,192 / 8,267 MB vs 7,884 / 8,164 / 8,305 MB at 5 / 10 / 15 min (within +-40 MB: the 16-byte tags are not
  visible); summary.txt `lua_large_heap 1`, `lua_large_foreign_frees 0`.

## RESULT 2026-11-16 evening: all verified fixes on (runs 212941 + 220330, no profiler, same save, speed 1)
| | original (trace fix only: 161055 / 162944) | all fixes |
|---|---|---|
| private bytes at 480 s | 7,502 / 7,546 MB | **6,365 / 6,364 MB (-1.15 GB)** |
| working set at 480 s | 6,339 / 6,390 MB | **5,234 / 5,225 MB** |
| private growth 600-1800 s | 34-38 MB/min (37.5 before the trace fix) | **23.9 / 25.9 MB/min** |
| ticks/s | 18.1-18.4 | 18.61 / 18.45 |
| asserts / crashes | 0 | 0 / 0; UI renderer flat at ~0.95 GB |
Defaults now in native\features.ini and tools\bench_run.ps1: lua_alloc=1, lua_alloc_heap=1, frc_prune=2,
calloc_big_kb=64, qb_unique=1, clone_free=1, tr_fix=2, dobj_cache_drop=2, ui_event_coalesce=1, heap_optimize_min=5.
UI crash note (run 205635): the CEF renderer OOM'd (0xE0000008) at ~28 min once; the engine then queued +1.6 GB of UI
events in 4 min -> ui_event_coalesce bounds that. The renderer stayed flat (~0.95 GB) in runs 212941 / 220330.
Perf findings (pathfinding waste, topology-wake hitches): docs\perf_astar_findings.md.

## Code fixes (2026-11-17, run 20261117_000242 vs run 202253, same profiler setup)
| | run 202253 | code fixes |
|---|---|---|
| private growth (604-2000 s) | 26.8 MB/min | **20.2 MB/min** |
| process heap free space kept | +7.1 MB/min | +6.2 MB/min |
| allocation churn | 161 GB / 23 min | **71 GB** |
| live GL buffers | 25k -> 45k | **flat ~25k** |
| GPU driver VirtualAlloc growth | 2-3 MB/min | 1.1 MB/min |
| topology wake | avg 55 ms, max 318 ms | avg 0.2 ms, max 0.28 ms |
| ticks/s | 18.3-18.6 | 18.76 (profiler on) |
- `topo_wake_fix=1`: FUN_1807780c0 O(N^2) registry copies (always-true membership test) -> one snapshot + live find.
- `event_copy_fix=1`: Lua event dispatch copies the listener table with a compact 2-bucket array.
- `batch_vbo_fix=1`: instanced batch records (instanceSurfaces) are erased without destroying their GL buffer (vanilla, one
  buffer per finished particle system) -> destroy it in erase(range) 0x126D690 / list clear 0x126ABD0.
- `gl_buffer_log=1` (diagnostic): structure_renderer.lua:73 keeps ~7.6k meshes (one per structure piece, stable, NOT a
  leak); footprint_widget.lua:192 829 (stable).
- `eng_alloc=1` (mimalloc 3.6.1 for engine malloc): stable but NOT better (+150-250 MB base, same growth, ~5 % more
  server time) -> off.
- Remaining ~20 MB/min: ACE spatial caches 4.3 + ACE filter-result caches 2.5 (fixed in ACE/AOC), process-heap
  fragmentation ~6, Lua data ~2, GPU driver ~1.

## Full attribution (2026-11-16 evening): every MB of private growth accounted for
Tooling: `native_heap=<KB>` now patches every non-Windows module + ucrtbase + the GPU driver (DriverStore) for heap calls,
tracks every direct VirtualAlloc commit exactly (with stack, `vmem_snapshots.tsv`), counts fibers/threads, and runs
HeapSummary every 5 min (holds the process-heap lock 0.7-0.95 s -> attribution runs only). `tools\mem_attribution.ps1`
prints the balance sheet; owners = first non-Windows frame, engine frames mapped to subsystems, other modules named
with the engine function above them.

Run `20261116_185946` (lua_alloc=1, trace fix on, idle 105-hearthling colony, window 604 -> 1995 s = 23.2 min):

| private growth +649 MB (28.0 MB/min) | MB | share |
|---|---|---|
| heap live (sampled; HeapSummary "allocated" agrees: +301 MB over its 20.6 min) | 322 | 50 % |
| heap free space kept committed (process heap: free 545 -> 732 MB in 20.6 min) | 227 | 35 % |
| GPU driver nvoglv64 VirtualAlloc (all under Horde3D createVertexBuffer / createIndexBuffer / FUN_1812531b0 / FUN_181252d20) | 59 | 9 % |
| not attributed (thread/fiber stacks, untracked callers, summary-time scaling) | 41 | 6 % |

Heap live growth by owner (MB in 23.2 min): SpatialCacheFiller 112 (ACE restock, Leak #2) / FilterResultCache 52 /
Lua large blocks via operator new 42 (Lua's own heap, GC sawtooth) / A* 19 / Horde3D geometry 16 / cubemitter 10 /
audio (OpenAL + sfml, same sounds twice) 14 / dm traces 6 / ExecutionFrame (Lua AI frames, working set) 6 / Effect 6 /
animation cache 5 / rest small.

## Engine findings from the attribution (RE: docs\re_server_growth.md, re_client_growth.md, re_misc_growth.md)
| # | source | verdict | fix (feature) | status |
|---|---|---|---|---|
| 3 | FilterResultCache keeps entries of destroyed entities forever (Lua clears only valid entities) | LEAK, engine + vanilla Lua | `frc_prune=2`: FRC registry (ctor 0xB86E30 / dtor 0xE8E800 hooks), 1/min incremental sweep at frame start vs the Simulation entity list (sim+0x11B8) | implemented, testing |
| 3b | number of FRCs grows (~11-30/min): fresh closures through fast_call_filter_fn (ACE restock storage path) | mod (ACE) | ACE patch 5 / AOC restock fixes | patch text |
| 4 | CachingAllocator big-block cache (alloc+0x1058) never frees, exact-size matched (A* bucket arrays 8-32 MB) | retention | `calloc_big_kb=64`: blocks >= 64 KB go straight to the engine CRT, cache drained once | implemented, testing; A* ms/tick unchanged at matched times |
| 5 | Particle systems all create Horde3D resource "qb"; each reload leaks the old vertex/index arrays + VBO/IBO | LEAK | `qb_unique=1`: hook FUN_181228660, unique "qb#N" names | implemented, testing (visuals: each particle system now draws its own mesh) |
| 6 | rpc TraceObjectRouter::RemoveTrace never rejects the trace's deferred -> HttpReactor pending map keeps it + last JSON until exit | LEAK (UI-churn driven) | `tr_fix=2`: own ref across RemoveTrace (client routers + client thread only), Reject(d, d+0xB0) after Client::ProcessJobQueue 0x22B690 returns; `tr_fix=1` = census (trace_router.tsv). Spec: docs\trace_router_fix_spec.md | implemented, not yet tested |
| 7 | Cubemitter instancing child (InstanceNodeWithInstancing) owns an unregistered geometry clone that is never deleted (2 GL buffers + arrays per particle system) | LEAK (GPU + heap) | `clone_free=1`: post-hook dtor body 0x127E730, delete clone via slot 0 (= 0x127E980, checked) unless the resource manager knows it | implemented, not yet tested. docs\re_gpu_growth.md |
| - | GPU driver growth otherwise: textures +18.5 MB/23 min (release path correct in code; counters gl_textures/gl_texture_mb added), instanced batch buffers (high-water) | likely churn / high-water | verify with counters | open |
| - | audio buffers per sound track, animation cache, shared-geometry cache (key bug: lookup key != insert key) | bounded caches | optional eviction | later |
| - | Process heap free space +9 MB/min | NT heap fragmentation/retention | `heap_optimize_min=5` experiment (HeapOptimizeResources: 3 ms per call) | testing |

## Run 4 (`20261116_202253`, all fixes + Lua large blocks in a private heap): attribution complete
- Balance over 23.1 min: private +620.7 MB = heap live +299.2 + heap free space kept +274.5 + GPU driver +48.4,
  **residual -1.4 MB (0 %)** -> every MB has an owner.
- Free space by heap (HeapSummary 624 -> 1858 s): Lua large-block heap 38 -> 43 MB (Lua is NOT the fragmenter);
  process heap (engine CRT) 493 -> 639 MB (+7 MB/min) = engine allocations.
- Churn (allocation volume): 161 GB in 23 min. Top: `FUN_18078ce20`/`FUN_180784f00` under `FUN_1807780c0`
  ("ipfs/itfs being awakened due to topology change") = ~127 GB of tiny allocations: per item(-path)finder it
  constructs two temporary unordered_maps by copying an empty 8-bucket template (`FUN_18076f920` <- engine+0x395FE50) ->
  hundreds of millions of malloc/free per half hour, CPU waste during building (topology changes). A* node pools
  (`FUN_180b54940`, ~80-100 KB chunks per search restart) 9.4 GB, `lua::events::trigger` (~150 KB blocks) 7.7 GB,
  Horde3D instance copies 12 GB. -> perf item (astar_log=1 also times the topology wake).
- Process heap decommit thresholds are the Windows defaults (exe load config 0/0) -> real fragmentation; a fix would
  mean moving engine allocations to another allocator (later, bigger job).

## Base memory (what is live right after load) - docs\re_base_memory.md, re_geometry_cpu_copies.md
| item | MB | status |
|---|---|---|
| Lua small-block pools waste (old LuaCachingAllocator) | ~530 | FIXED (lua_alloc=1) |
| DataObject protobuf streaming cache (copy of every DataStore's Lua data, never reused in single player) | ~550 measured (339 data + heap) | FIXED (dobj_cache_drop=2): run 5 private 6,335 vs 6,880 MB at matched time; 257k sends, 0 cache hits |
| Horde3D voxel geometry CPU copies | 206 | mostly needed (mesh merger, picking); ~25 MB freeable |
| QubicleFile cache after load | ~46 | candidate |
| network SendQueue free list | 32-64 | candidate |
| sounds held twice (SFML + OpenAL) | ~40-60 | candidate (medium-high risk) |

## Other growth (earlier notes)
- SpatialCacheFiller (FUN_18079a330 → quadtree insert FUN_180798b90, physics/quadtree.h; unordered_map rehash FUN_18079bd70
  and node allocations): +4.3 MB/min (still +3.9 with the trace fix).
  - Filler logic (SpatialCacheFiller::vfunc_2 0x180B34050) handles add(1)/changed(4)/removed(3)/moved(2) correctly;
    cache = filler+0xb8, quadtree = cache+0x60 (`QuadTree<int>`, id map @+0x20, root shared_ptr<Node> @+0x10; Node =
    unordered_map (items) + bounds @+0x40 + children vector @+0x58), split at a count threshold, children never merged.
  - Live walk (tools\quadtree_walk.ps1, run `20261116_160649`): the first 16 caches are SMALL (0–1,938 items, ≤25 nodes,
    ids == items in nodes) → no per-tree leak. But new fillers kept appearing (16 within ~1 min of load) → next check: how
    many SpatialCache/Filler instances exist over time (hook census added: "SpatialCacheFiller census" lines in hook.log).
- FilterResultCache::consider_entity → CachingAllocator small-object pools: +2.1 MB/min (entries for destroyed entities?).
- Lua allocator pools: +2.1 MB/min (pool high-water mark, fragmentation across size classes).
- om::Effect / FUN_18042ac70 object creation: ~1.3 MB/min.
