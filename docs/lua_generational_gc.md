# Generational GC for the game's Lua 5.1 (design, 2026-11-17)

**BACK AS A PLAYER OPTION 2026-12-03 (release 1.1, default OFF):** Settings > System > "Lua garbage collector", live,
no restart; the entry states the memory cost. See "Player option (1.1)" at the end of this document; the archive note
below is the history.

**ARCHIVED 2026-11-18 (user decision: memory first).** Section-end result: on par or slightly faster than the incremental
collector (100 save 16.64 vs 16.58 ticks/s, 200 save 16.54 vs 16.07) with fewer long Lua updates, but **+1.3-2 GB process
memory** (old objects that die are only found by the next major; finalized userdata are freed one major later). The
whole implementation - the `RADIANT_LUA_GENGC` / `RADIANT_LUA_GENCHECK` code in `hook\lua51\src`, the `gen` /
`gendebug` build flavours, the hook switches `lua_gc_gen`, `lua_gc_nursery_kb`, `lua_gc_minormajor`, `lua_gc_finpace`,
`lua_gc_udage`, the test-matrix configurations and the heap checker - lives on **branch `archive/gen-gc`, tag
`gen-gc-archive`**; local build and test outputs in `archive\gen_gc\` (not in git). Removed from `main` in a way that
leaves the normal Lua dll byte-identical in code (`.text`, `.data`, `.pdata` equal to the deployed dll): the registry
cards, the GC prefetch and the atomic() counters the incremental collector uses all stay. Some shared header fields and
compile-time-false checks remain (inert). The rest of this document is the record of that work.

Original status line: **design + measurement**. The dev-copy Lua is the source rebuild with the GC prefetch
(`hook\lua51`, see `test\RESULTS.md`).

## Goal

Remove the remaining Lua GC stalls and most of the GC CPU, without changing anything a mod can observe except *when*
garbage is freed.

Today, with the prefetch, every full collection costs:

- an atomic() pause of ~39 ms average and up to ~93 ms (105 hearthlings), ~300 ms at +50 hearthlings without prefetch;
- an incremental mark of the whole heap (~1 GB server Lua) every ~3-4 s. `traversetable` is the hottest function of the
  server thread (phase 1 profile), and GC fills ~26 % of the server's time.

Both scale with the *whole* heap. A generational collector mostly works on *new* objects.

## What we know (measured)

| fact | value | source |
|---|---|---|
| server Lua heap | 0.95-1.3 GB | mem_breakdown |
| userdata alive at atomic() | 1.64-1.84 M, 61-65 % of them garbage | gc census, run 045452 |
| new userdata | ~275k/s (weak_ptr<Entity> wrappers, Point3, CompoundAction, Transform, AIContext, ...) | census |
| userdata with `__gc` | all luabind objects, i.e. ~all | census |
| full cycle period | ~3.4 s (349 cycles / 20 min) | run 073526 |
| atomic(), prefetch build | avg 38.9 ms, max 92.7 ms | run 073526 |
| server Lua allocation, gameplay | **~12 MB/s** | lifetime probe, run 20261117_081353 |
| server births/s, gameplay | udata ~63-71k, closures ~49-58k, tables ~15.6k, upvalues ~5.3k, strings ~700, protos ~4, threads ~0 | same |
| time from birth to *free* | udata mostly 4-16 s, closures 1-8 s, tables 1-8 s: dominated by GC latency (a cycle every ~3.4 s), so not the real lifetime | same |
| reachable at the first atomic() after birth, by age (run 20261117_083239) | udata 12 % at < 0.1 s, 9 % at 0.25-0.5 s, 7.5 % at 0.5-1 s, 5 % at 1-4 s; closures ~5 % → 4 %; tables ~28 % flat (temporary or long-lived, little in between); strings ~28 % flat | probe v3 |
| live coroutines (threads) | ~280-290 | probe v3 |
| old tables (> 1 s) written per 0.5 s | **~1,550-1,800 tables, ~2.07-2.10 M slots**, every epoch (1,807 of 1,867) | probe v3 |
| ... of which the Lua registry | **one table: 2.0 M of the 2.07 M slots** (array part ~2 M: `luaL_ref` handles held by C++), written in every epoch | probe v4, run 20261117_085118 |
| ... everything else | ~70k slots per 0.5 s (small tables 19k, < 1k 16k, < 16k 28k, one 16k array table, a few 8k maps incl. AI "custom action" and a weak table) | probe v4 |

**Verdict (2026-11-17): go.** Young objects die fast enough (≥ 88 % of userdata and ~95 % of closures are garbage before
0.1 s), and the only big re-traversal cost is a single table, the registry. Its array part is written through
`lua_rawseti` (`luaL_ref` / `luaL_unref`), so a **card table for large array parts** (one dirty byte per chunk of slots,
set by the barrier) makes its cost proportional to the chunks actually written instead of 2 M slots. Without the
registry, a young collection would re-traverse ~70k slots + ~280 threads, plus sweep ~70k young objects and mark ~7k
survivors per 0.5 s: estimate a few ms, against today's ~39 ms atomic() every ~3.4 s plus a full incremental mark.

Note: an earlier census estimate of "275k new userdata/s" came from garbage per cycle; the probe counts every birth:
~67k userdata/s. Strings are rare (~700/s), so keeping them out of young collections costs almost nothing.

## How Lua 5.4 / 5.5 do it (reference design)

- Every object has an age (3 bits): new, survival, old0 (made old by a barrier), old1 (just promoted), old, touched1,
  touched2. Lists are ordered newest first and split by pointers into new / survival / old1 / really old, for the main list
  and for the finalizer list.
- **Young collection**: old objects are black and are never traversed, except (a) tables touched since the last
  collection (backward barrier → `grayagain`), (b) objects promoted last time (old1: they may still point to younger
  objects), (c) threads (stacks have no barriers, they are always traversed). Then atomic(), then only the young part of
  each list is swept; survivors age by one step; an object that survives two young collections becomes old.
- **Barriers**: forward barrier (old black object gets a pointer to a new white object): the new object is marked and, if
  the parent is old, gets age old0. Backward barrier (tables): the table becomes gray again and goes to `grayagain`.
- **Major collection** when the heap grew by `genmajormul` (100 %) since the last major one. In 5.4 that is one
  stop-the-world full collection. **Lua 5.5 does major collections incrementally** ("major garbage collections done
  incrementally", 5.5 readme): this is what a game needs, a 1 GB stop-the-world collection would freeze for seconds.

### Lua 5.5.1 details that matter here (read from `third_party\lua_ref\lua-5.5.1\src\lgc.c`, sha256 verified)

- Modes: `KGC_INC`, `KGC_GENMINOR` (young collections), `KGC_GENMAJOR` (incremental major cycles inside gen mode).
- A young collection (`youngcollection`) is **one stop-the-world call**: `markold` (old1 objects of `allgc`, all of
  `finobj` up to `finobjrold`, `tobefnz`), `atomic()`, then `sweepgen` over new + survival of `allgc` and `finobj`, then
  `correctgraylists` (touched1 → touched2 stay listed, touched2 → old leave, threads stay). Minor collections run each
  time the heap grew `genminormul` (20 %) of the bytes alive after the last major collection.
- Minor → major (`checkminormajor`): when bytes promoted to old since the last major exceed `minormajor` (70 %) of the
  bytes alive after it. `minor2inc` then drops the partitions and **continues as an incremental cycle from the sweep
  state** (everything black is swept back to white, incrementally), then a normal incremental mark and atomic().
- Major → minor (`checkmajorminor`, right after a major cycle's atomic()): if the cycle frees more than `majorminor`
  (50 %) of the bytes added since the last major, `atomic2gen` → `sweep2old` over **the whole heap in one go**: every
  survivor becomes old (black, threads into `grayagain`, open upvalues gray). **This is a full stop-the-world sweep of
  the heap** (millions of objects here: tens to hundreds of ms). For us it must become incremental.
- Barriers: forward `luaC_barrier_` marks the young object, and makes it old0 when the parent is old; in gen mode it
  never whitens the parent (gen sweep cannot tell white from dead). Backward `luaC_barrierback_`: a black table goes
  gray into `grayagain` and gets age touched1.
- `genlink`: after traversal a touched1 object goes back to `grayagain`; touched2 becomes old.
- Threads: always traversed when old (`traversethread` relinks old threads into `grayagain`).
- Finalizers: `separatetobefnz` stops at `finobjold1`, so a young collection only checks young finalizable objects.
  This is the part that removes today's 1.7 M-userdata walk from the frequent collections.
- Strings: 5.5 keeps strings in `allgc` (generations like everything else) and in the string table by a separate link;
  `freeobj` unlinks them from the table. Our 5.1 keeps them only in the table chains.

### Gaps between 5.5 and what this game needs

1. `atomic2gen` (major → minor) is a full stop-the-world sweep. Needed: an **incremental "sweep to old"**, with the
   barriers already behaving as in gen mode for swept objects (a 5.1 sweep-phase barrier whitens the parent, which in
   gen mode would get a live old object freed).
2. A young collection is stop-the-world and its cost grows with everything allocated since the previous one (sweep of
   dead young objects). Needed: young collections small and frequent, placed in the engine's idle window.
3. 5.1 specifics: no age bits, udata list instead of `finobj` (all udata have `__gc` here, so equivalent), strings outside
   the object lists, the Radiant GC gate and step loop.

## Cost model for this game (why the nursery size is the main knob)

Lua's collector does not move objects, so a young collection must still visit every **dead** young object to free it,
and every young userdata to check for a finalizer. Its pause is therefore roughly

    pause ≈ young objects × (sweep + finalizer check) + young survivors × mark + touched tables + all threads + roots

not "survivors only" as in a copying collector. At ~275k userdata/s plus tables, strings and closures, a young collection
every few seconds would visit millions of objects and pause longer than today's atomic(). So:

- young collections must be **small and frequent** (target: well under 10 ms each);
- they should run **in the engine's idle GC window** (`lua_gc(STEP)` loop in `C74010`), not when an allocation in the
  middle of a Lua update crosses a threshold;
- the young sweep and the finalizer check walk recently allocated, cache-warm objects, newest first (prefetchable).

The lifetime probe answers how small "small" can be: if most objects die within ~0.5 s, a 0.25-0.5 s nursery keeps
promotions (old garbage, which only a major collection frees) low.

## Mapping onto our Lua 5.1 (what has to change)

| 5.4 concept | our 5.1 | plan |
|---|---|---|
| `allgc` newest first | `rootgc` newest first (tables, closures, protos, threads, closed upvalues) | partition pointers like 5.4 |
| `finobj` list | all userdata in one list after `mainthread`, newest first; GCTM re-inserts at the head | partition pointers; ~all udata have `__gc` so it is effectively 5.4's `finobj` |
| short strings in `allgc` | strings live only in the string-table chains (`strt`) | **open question**: a young-string vector, or strings swept only by major collections (white-parity rules need care) |
| age bits | `marked` has only bit 7 free; every header has padding after `marked` (+0xA..+0xF; userdata use +0xA/+0xC for the prefetch hints) | age byte in the header padding; move the userdata prefetch tag if needed |
| `luaC_barrier_` / `barrierback_` | `luaC_barrierf` / `luaC_barrierback` (+ upvalue, metatable, proto sites) | gen-mode branches |
| incremental major (5.5) | the existing 5.1 incremental cycle (prefetch atomic ~39 ms) | run it as the major collection, then convert survivors to old while sweeping |
| `lua_gc` modes | Radiant: GC gate (`gcgate`, closed outside the idle window), `gchook` around `luaC_step`, engine loop `lua_gc(STEP, 5)` until the frame budget | young collections triggered from the STEP loop (idle time) first; allocation-triggered only as a backstop |
| threads | Coco: every coroutine has its own C stack; the AI has many coroutines | always traversed in young collections (count them: probe) |

### Decision: strings are freed only by major collections

5.1 keeps strings only in the string-table chains (their `next` field *is* the chain link), not in `rootgc`. Moving
them into the object lists like 5.5 means a new link field in `TString` and a rewrite of `lstring.c`. Instead:

- **Young collections never free strings.** Marking still reaches them (a string reachable from a young object or a
  stack gets its white bits cleared), so the only effect is that a young dead string stays allocated until the next
  major collection (strings are small; their bytes count towards the major trigger).
- **The danger and its fix:** after a young collection flips the current white, an old string that nothing re-marked
  looks "dead" (it carries the other white). A major collection that started with 5.5's "sweep everything to white"
  pass would then *free a live string* still referenced by an old table. So a major collection starts with a
  **whitening pass over the string table that frees nothing** (every string → current white), then a full mark, then
  the normal 5.1 string sweep after atomic() frees what is really dead.
- Rules this relies on (must hold, checked by the invariant checker): every string reachable from an old object is
  non-white (old strings are made non-white when entering gen mode; a young string stored into an old object goes
  through the forward barrier, which marks it); `luaS_newlstr` resurrects a dead-looking string on lookup (5.1 already
  does: `if (isdead) changewhite`).

Things that must stay exactly as they are: object identity, `pairs` order, weak-table semantics (only *when* entries
disappear may change), finalizers run once, in the 5.1 order rules for one batch, resurrection works, `collectgarbage()`
API results (`count` etc.), `lua_close` frees everything.

## Design v2 (after the probes)

### Ages
- `CommonHeader` gets one byte, `gcage`, right after `marked` (offset +10). Every object header has at least 5 bytes of
  padding after `marked` on x64, so no struct changes size: TString reserved +11/hash +12, Udata pftag +11/pfidx +12,
  Table flags +11/lsizenode +12, Closure isC +11/nupvalues +12, lua_State status +11. Nothing outside the dll reads object
  headers (the engine and luabind use the API; the hook reads internals only on the original dll).
- Values as 5.5: new, survival, old0, old1, old, touched1, touched2. Set at every creation site (luaC_link, newlstr,
  luaS_newudata, luaF_findupval, lua_newstate's main thread). In incremental mode the byte is written and ignored.

### Lists (5.1's one chain, split in two segments)
`rootgc` = [tables, closures, protos, threads, closed upvalues: newest .. oldest] → main thread → [userdata: newest .. oldest].
Partition pointers per segment, as 5.5's `allgc` (`survival`, `old1`, `reallyold`, `firstold1`) and `finobj`
(`finobjsur`, `finobjold1`, `finobjrold`). The main thread is the fixed boundary (old forever). Objects that come back to a
list head while old (closed upvalues via `luaC_linkupval`, finalized udata via GCTM) set `firstold1` as 5.5's
`udata2finalize` does.

### Young collection (stop-the-world, in the engine's idle GC window)
1. `markold` over old1 objects (segment A from `firstold1`, segment B up to `finobjrold`, the tmudata ring).
2. Roots: running thread, main thread, globals, registry, `mt[]` (5.1 sets `mt[]` without a barrier). Gray lists from
   barriers since the last collection are kept (5.1's `markroot` would clear them: not called in gen mode).
3. atomic(): remarkupvals, gray, weak, grayagain (threads + touched tables + registry dirty cards), **separate only the
   young udata** (stop at `finobjold1`), marktmu, propagate, cleartable, flip white.
4. `sweepgen` over new + survival of both segments; strings are not swept (see above); open upvalues of swept young
   threads are swept with them.
5. `correctgraylists` as 5.5 (touched1 → touched2 stay, threads stay, the rest leaves).
6. Finalizers are **not** all run at the end (5.5 does): the ~30k luabind `__gc` per collection stay in tmudata and run in
   batches in the following GC steps, like 5.1's GCSfinalize, so the pause stays small.

### The registry: card table + slot-precise barrier
Only the registry gets cards (one byte per 128 array slots, malloc'd outside Lua's accounting). A young collection
traverses only dirty cards (dirty1 → dirty2 → clean, mirroring touched1/touched2).

- v1 (in game, run 20261117_110309): cards only from `lua_rawseti`. The registry was still re-traversed **whole in 99 %**
  of young collections (2.2 M slots, ~11 ms of the 32 ms young pause): `luaL_ref` appends beyond the array part (new keys
  land in the hash part) and the C++ side also writes through `lua_rawset` / `lua_settable`.
- v2 (slot-precise): every store whose slot is known passes it to the barrier (`luaC_barriertslot`: `luaV_settable`,
  `OP_SETLIST`, `lua_rawset`, `lua_rawseti`, the key store in `luaH_newkey`). For the registry in minor mode: array slot →
  its card; hash slot (value or key) → one hash-dirty flag (1 → 2 → clean, the whole hash part re-marked while set); any
  other table → the normal backward barrier. A resize of the registry (values move between the array and hash parts, so
  the marks no longer match) falls back to the whole-table barrier once (`luaC_regresized`; rare, the parts double).
  The checker exempts dirty cards and the hash part while flagged; the GENBREAK=2 self-test drops card marks.
  Stats v4: slots re-marked per collection and how often the hash part was re-marked.

### Major collections and the way back
- Minor → major when bytes promoted since the last major exceed 70 % of the bytes alive after it (5.5 default).
- Major = today's incremental cycle (prefetch atomic(), incremental sweep), entered as 5.5's `minor2inc`.
- Major → minor (`atomic2gen`): **v1 keeps 5.5's stop-the-world `sweep2old`** (exact semantics, least risk) and measures its
  cost; an incremental sweep-to-old (barriers in gen semantics for already-swept objects) is v2 if that pause matters.

### Engine integration
- The GC gate is respected (no work while closed). `lua_gc(STEP)` in gen mode: run a batch of pending finalizers, else a
  young collection if the young bytes passed half the nursery size, else return "cycle finished" so the engine's loop
  stops early. The allocation trigger (`luaC_checkGC`) runs a young collection only at 2 × the nursery size (backstop).
- Nursery size: start at ~6 MB of young allocation (~0.5 s at the measured 12 MB/s); tune by measurement.
- `LUA_GCCOLLECT`: full collection, then back to gen mode (5.5 `fullgen`).
- Switch: environment variable `RADIANT_LUA_GCMODE=gen` read at `lua_newstate` (the hook sets it from `features.ini`
  `lua_gc_gen=1` before any state exists); default incremental = exactly today's behaviour. Gen mode is entered at the
  first GC step after the state's heap passes 64 MB (after startup).
- Safety net: a consistency failure found by the (debug) checker or an internal invariant check switches the state back
  to incremental mode (`luaC_changemode(INC)` = 5.5 `minor2inc`), logged through `radiant_gcstats`.

### Stages (each one tested before the next)
1. Header age byte + creation sites + mode plumbing, gen mode not reachable yet: difftest must stay at 0 differences.
2. Young collection + barriers + partitions, offline only, with a debug build (lua_assert on) and an invariant checker run
   after every collection: torture tests (random graphs, weak tables, finalizers + resurrection, coroutines + open upvalues,
   metatables, `lua_close` with everything alive).
3. Major cycle in gen mode, `sweep2old`, `fullgen`, mode switches at runtime.
4. Registry card table.
5. Engine integration (STEP semantics, gate, nursery trigger); offline benchmark; then in game (base vs ours on the 100 and
   200 saves); then the user's play test.

## Status (2026-11-17 ~10:00)

- **Stage 1 done**: age byte, gen fields, switch. Lesson: our global_State fields shifted Lua's memory count by 88 bytes
  and changed the GC timing (difftest finalization-order line) -> excluded from totalbytes (`LG_ACCOUNTED`), 0 differences.
- **Stage 2 done** (young collection, barriers, sweeps, minor<->major, fullgen, idle step) **and stage 4 done** (registry
  cards in `lua_rawseti`). One bug of the port itself was found while writing the checker and fixed: an open upvalue of an
  old thread never ages (5.1 keeps open upvalues in the thread's list), so closing it outside a sweep now makes it old.
- Tests (`hook\lua51\test\lua_difftest.cpp`, 3,310 lines: behaviour, bytecode of 3,195 mod files, GC order test,
  order-independent finalizer set, [gentorture] t1-t12 incl. the real registry through luaL_ref):
  | build / mode | result |
  |---|---|
  | normal build | 0 differences |
  | gen build, mode off | 0 differences |
  | gen build, mode on (release) | only GC-timing lines differ; 0 behaviour differences |
  | gendebug (checker after every collection + lua_assert on), nursery 16 KB: 2,398 young, 19 majors, 20 back-to-minor, 11 full collects | 0 violations, 0 behaviour differences |
  | gendebug, forced majors (5 %): 490 young, 29 majors | 0 violations |
  | self-tests: backward barrier disabled / registry card marks dropped | checker fires at once (DANGLING, OLD->YOUNG) |
- Finalized object SET identical to the original in every mode; 0 finalizers lost their weak key.
- **Incremental sweep-to-old done** (major -> minor without 5.5's stop-the-world sweep of the whole heap; estimated
  0.3-1 s per switch in game otherwise, one switch per ~8 min from the probe's promotion rate). The game runs between
  sweep steps; rules: gen-mode barriers with old0 for any black parent, closing upvalues become old, objects created
  meanwhile are never swept (start positions behind the heads), weak tables blackened at the start (5.1 leaves them gray,
  a store into a gray table passes no barrier), and tables touched during the sweep stay touched1 at the end (5.5's
  correctgraylists would age them to touched2 and lose a traversal - the checker caught this: OLD->YOUNG). Last step
  of the switch: max 0.7 ms. Test matrix incl. nursery 8 KB with a major at every opportunity (42 majors): 0 violations,
  0 behaviour differences; self-tests still caught. Gen release micro-benchmark 0.328 s vs ~0.40 s incremental.
- Switch into gen mode also rides on a normal incremental cycle (no stop-the-world full mark).
- Next: in game. (1) gendebug with the checker (slow, a few dozen collections of the real game's heap, log via
  `RADIANT_LUA_GENCHECK_LOG`), (2) release gen build hands-off on the 100 and 200 saves vs base game and vs ours-incremental.

## In game, run 1 (20261117_110309, 100 save, 15 min hands-off, nursery 6 MB)

| | base game | ours, incremental | ours + gen GC (run 1) |
|---|---|---|---|
| ticks/s | 15.31 | **16.17** | 14.8 |
| lua_update ms/tick | 18.2 | 17.9 | 22.9 |
| game updates >= 250 ms | 100 | **54** | 204 |
| GC pauses avg / max | 192 / 448 ms | **54 / 110 ms** | young 73 / 627 ms, major 56 / 574 ms |
| Lua slab live end / peak | (stock allocator) | **957 / 1,674 MB** | 1,643 / 3,001 MB |

Per minute: young collections ~26-35 ms in calm minutes, but **330-460 ms on average for the minute after each major
cycle**; promotion ~250 MB/min, heap 1.3 -> 2.5 GB between majors, a major every ~3.5 min.

Causes:
1. **Registry re-traversed whole in 99 %** of young collections (~11 ms): the card table only covered `lua_rawseti`.
   Fixed: slot-precise barrier (section above).
2. **Waiting finalizations walked whole by every young collection** (prologue, marktmu, gen_agetmu): a major cycle
   leaves ~1 M dead udata waiting, so each young collection paid for all of them. Fixed: tmudata is FIFO and its head
   is a settled prefix (old + black: 5.5 does nothing with those either: markold only re-marks OLD1, markbeingfnz only
   white ones, sweepgen keeps OLD); `g->tmuold` marks its end, walks start after it, the prefix grows at the end of
   each young collection and shrinks as GCTM takes the head. Checker: TMUPREFIX / TMUCOUNT; self-test GENBREAK=4.
3. **Finalizers too slow (time slices), so waiting udata aged to old** (5.5 ages tobefnz like everything else, and must:
   other objects age in lockstep with them) and, finalized only once old, stayed as old garbage until the next major:
   ~60k luabind udata/s, the bulk of the promotion. Fixed: 5.1's own pace while any are waiting (20 finalizers per KB
   allocated, a step every 16 KB; RADIANT_LUA_GCFINPACE), so a young collection's batch is finalized long before the
   next one and those udata die young. Udata that die as survivals still end up old (5.5 identical).
4. Nursery 6 MB = a young collection every ~1 s of allocation: raised to 12 MB (idle trigger 6 MB, allocation backstop
   24 MB ~ 2 s).

Stats v4 add: registry slots re-marked / hash re-marks; finalizers waiting (latest, most), run, time and us each.

## In game, run 2 (20261117_115441, same save and window, fixes above, nursery 12 MB)

| | base game | ours, incremental | gen run 1 | gen run 2 |
|---|---|---|---|---|
| ticks/s | 15.31 | 16.17 | 14.8 | **16.22** |
| lua_update ms/tick | 18.2 | 17.9 | 22.9 | **15.1** |
| game updates >= 250 ms | 100 | 54 | 204 | **40** |
| game updates >= 100 ms | 217 | 222 | 330 | 227 |
| GC pauses | 192 avg / 448 max | **54 / 110** | young 73 / 627 | young 63 / 216; 4 major atomic() 300-701 ms |
| Lua slab live end / peak | (stock allocator) | **957 / 1,674 MB** | 1,643 / 3,001 MB | 2,184 / 3,626 MB |

- Fixed: no young collection above 250 ms any more (run 1: 221); registry re-traversed whole in 18 % (was 99 %).
- Not fixed: **promotion stays 120-530 MB/min.** Per young collection 17.5 MB young, ~350k objects swept, ~167k freed:
  roughly a third of new bytes survive two young collections (~2.5 s). The lifetime probe saw tables "28 % flat"
  (alive at every age): this game keeps many tables for seconds to minutes. They die old, so the heap grows to 2-2.6 GB
  between majors (every ~2-3 min), and each major's atomic() (5.1 separateudata over every udata, marktmu) pays for
  that heap: 300-700 ms. Each major also leaves up to **5.7 M udata waiting** for finalizers; FIFO order puts the young
  collections' batches behind them, so those age to old too (promotion peaks of 424-533 MB/min right after majors).
- Verdict: same throughput as the incremental collector, fewer medium stutters, but 2.3x the Lua memory and rare
  0.3-0.7 s freezes at major collections. Not a win for this workload as is. If revisited: young batches finalized
  before a major's backlog (a second ring), a lower minor->major threshold to cap the heap, and the major's atomic()
  cost. Display bug: "us each" divides gen-slice time by finalizers of every mode.

## Round 3 (commit b9612ad) and in-game run 3 (20261117_123239)

Changes: young collections' udata get their own ring (tmuyoung), finalized before a major's backlog; a major's
separations are made old at separation (no walk when switching back); finalized old+black udata go into the userdata
segment's really-old part; a major cycle rebuilds the udata-list prefetch snapshot incrementally during its mark;
registry cards of 16 slots; new separations marked in the separation walk, the batch aged from a prefetched array;
minor->major threshold 40 %. Bug the matrix caught on the way: lua_close separates every udata (the ureallyold node too),
so gen mode is left there first.

| | base game | ours, incremental | gen run 2 | gen run 3 |
|---|---|---|---|---|
| ticks/s | 15.31 | 16.17 | 16.22 | **16.76** |
| lua_update ms/tick | 18.2 | 17.9 | 15.1 | **15.0** |
| game updates >= 250 ms | 100 | 54 | 40 | **9** |
| game updates >= 100 ms | 217 | 222 | 227 | **161** |
| frames <= 56 ms | 59.4 % | 56.8 % | 57.5 % | **62.0 %** |
| GC pauses | 192 avg / 448 max | 54 / **110** | young 63 / 216, major 300-701 | young 50 / 118, major <= 172 |
| switch back to minor | | | 107 avg / 173 max ms | **0.33 / 0.5 ms** |
| Lua slab live end / peak | (stock) | **957 / 1,674 MB** | 2,184 / 3,626 MB | 1,890 / 2,282 MB |

Speed +3.6 % over ours is inside the measured run-to-run noise (~4 %): needs a repeat. Stutters (>= 250 ms 54 -> 9) are a
clear gain. Remaining: registry fully re-traversed in 46 % of young collections (its hash part is rebuilt every few
seconds; the resize fallback was the whole-table barrier) -> fixed after the run: same array size = nothing to do, array
grown/shrunk = card states and hash flag exchanged for the moved range (difftest t15 + self-test 7). Memory still above
the incremental collector (promotion ~150 MB/min, majors every ~4 min).

## In-game run 4 (20261117_125828, commit 655cdea: + precise registry resize)

| | base game | ours, incremental | gen run 3 | gen run 4 |
|---|---|---|---|---|
| ticks/s | 15.31 | 16.17 | 16.76 | **16.87** |
| lua_update ms/tick | 18.2 | 17.9 | 15.0 | **13.1** |
| game updates >= 250 ms | 100 | 54 | 9 | **4** |
| game updates >= 100 ms | 217 | 222 | 161 | **105** |
| frames <= 56 ms | 59.4 % | 56.8 % | 62.0 % | **65.4 %** |
| young collections | | | avg 50 / max 118 ms | **avg 39 / max 99 ms** |
| major atomic() max | | 110 ms (every cycle) | 172 ms | 183 ms (4 majors in 15 min) |
| Lua slab live end / peak | (stock) | **957 / 1,674 MB** | 1,890 / 2,282 MB | 1,317 / 2,646 MB |

Registry fully re-traversed in 0 % of young collections (753 registry resizes in minor mode, now free). Two runs in a row
above the incremental collector: ~+4 % ticks/s, about half the >= 100 ms updates, a tenth of the >= 250 ms ones.
Trade-off: Lua heap peak ~+60 % (old garbage between majors: promotion ~150 MB/min, majors every ~3.5 min, base after a
major 1.3-1.6 GB incl. the major's dead finalized udata, freed only by the next major). Knob if memory matters:
`lua_gc_minormajor` (default 40; lower = smaller heap, more majors). Not yet the dev default: the user's play test first.

## 200 save (2026-11-17 afternoon): gen GC is NOT a win there

| 200 save, 15 min | base game | ours | ours + nav fix | gen + nav fix (run 20261117_135852) |
|---|---|---|---|---|
| ticks/s | 12.71 | 16.23 | **16.29** | 12.74 |
| lua_update ms/tick | 24.8 | 22.8 | 22.7 | 44.3 |
| game updates >= 250 ms | 96 | 58 | 58 | 352 |
| Lua slab peak | | 1,767 MB | 1,764 MB | 3,543 MB |

- Same gameplay in all runs (ACE mining zone functions called ~1,400-1,550 times in each), but under gen mode each call
  of allocation/string-heavy Lua was 5-8x slower (`_add_top_facing_blocks` 9.4 ms vs 1.2-1.7 ms, `writeit` 12.9 vs ~2 ms).
  The first 3 minutes matched ours; then lua_update climbed (worst minutes 80-107 ms/tick). GC's own measured work
  (young collections ~31 s, finalizer slices ~20 s per 15 min) explains only part of it.
- Native profile (run 20261117_143919, native_prof=3, map file `build_gen\lua-5.1.5.map`, `tools\lua_prof_names.ps1`):
  Lua DLL leaf frames only ~24 % of server samples (luaH_get 3 %, luaV_execute 2.3 %, traversetable 1.9 %, luaS_newlstr
  1.3 %, markold / sweepgen / separateudata ~1 % each); engine C++ leaf ~57 %. So the extra time is engine work, not the
  Lua VM or the collector itself. Needed next: the same profile for ours on the 200 save, then diff.
- Hypothesis to test first: "zombie" objects. A luabind object that dies after being promoted is finalized only at the
  next major (minutes); until then its C++ side (pathfinders, traces, timers, ...) stays alive and keeps working, and
  keeps calling into Lua. The incremental collector finalizes such objects within one cycle (~7 s). That would raise
  engine work with the heap size and between majors, as observed. Test: count live luabind objects by C++ type over time
  (the hook's census, lua_gc_census) for gen vs ours on the 200 save.
- Until resolved: gen GC stays opt-in (off by default).
- Matched profile of ours (run 20261117_153240, same settings, `tools\prof_diff.ps1`): the Lua VM cost is the same in
  both (luaH_get, luaV_execute equal; gen spends ~3 ms/tick less in full marking/sweeping and ~1.7 more in its young
  walks). What grows under gen is one engine call chain, +5-6 ms/tick: AI (`radiant::lua::ai::vfunc_23`) -> data model
  `modify` -> listener notification `0x1803738E0` (vector of weak_ptr listeners, expired ones pruned) -> nav `0x18068F1A0`
  -> A* pathfinder handler `0x180BA5ED0` (uses AStarPathFinder::get_id). Fits the zombie theory: pathfinders owned by
  promoted-then-dead Lua objects stay registered as listeners until a major finalizes their owners.
- Test: the same run with majors at 10 % promotion (`lua_gc_minormajor=10`) instead of 40 % (zombies live ~4x shorter).
  Result (run 20261117_154844): **15.47 ticks/s** (40 %: 12.74; ours + nav fix 16.29; base 12.71), lua_update 27.7
  ms/tick and flat over the run (40 %: 44.3, climbing), >= 250 ms updates 28 (ours 58), >= 100 ms 474 (ours 264),
  Lua slab 1,550 / 2,262 MB (ours 1,346 / 1,764). Zombie theory confirmed: the shorter old garbage lives, the less the
  engine works for dead objects. But even so gen stays ~5 % below the incremental collector at 200 hearthlings: 13 majors
  in 15 min (each a full incremental cycle) plus young collections of ~69 ms (as long as ours' atomic, twice as often).
- Lesson for any collector here: dead luabind objects are not free until finalized; their engine side (pathfinders as
  data-model listeners, ...) keeps working. Finalizing them sooner matters. Candidate experiment for the incremental
  collector: a shorter GC pause (setpause < 200) = more frequent cycles = shorter zombie life, at more GC work.

## Zombie fixes (2026-11-17 evening, user decision "zombies first")

### (a) Which zombies: the probe (hook feature `pf_zombie=1`)
Hooks on the A* pathfinder ctor `0xB36E20` (creating Lua stack, 6 frames, via `lua_getstack`/`lua_getinfo` of the state that
just passed the name in), dtor `0xB381E0` (whether the Lua dll is on the native stack = GC finalization), Lua `destroy()` of
A* (`0xE39070`) and item pathfinders (`0xE394B0`), the destination entity-change handler `0xBA5ED0` (the chain the matched
profile showed growing under gen) and A* Work, split by the pathfinder's state at that moment (active / stopped / destroyed).
Output `pf_zombie.tsv` (per creating stack) and `pf_zombie_timeline.tsv` (per minute).

Assumption going in: Lua drops pathfinders without `destroy()`. **The data said otherwise:**
- A* pathfinders (`astar_search.lua:100` via `pathfinder_component.lua:138`, `chase_entity_action.lua:226`, ...): `destroy()`
  is called for ~all of them, and by then they have **no destinations left** (0 of 5-10k destroyed-not-freed ones). Their
  zombie window is harmless (memory only).
- **Item pathfinders** (`pathfinder_component.lua:234` `create_item_path_finder`, from ACE `clear_item_action` and vanilla
  `dig_action` / `run_to_entity_type`): each owns an internal AStarPathFinder (its ctor `0xB55520` makes it through the A*
  factory `0xB3D8B0`; shared_ptr at `ipf+0xB8`) that keeps **every candidate item as a destination**. `destroy()` (stop
  `0xB5C820` + unregister) does not clear them, and the Lua API has no call that does (ItemPathFinder methods: set_max_distance,
  get_id, get_progress, get_name, get_start_location, set_source, add_query, get_search_count, start, destroy). Until Lua
  finalizes the userdata, every change of every candidate item runs the handler (region rebuild `0xBA67A0` + notify).

| 200 save, 10 min probe | gen GC (run 20261117_180654) | incremental (run 20261117_182149) |
|---|---|---|
| item pathfinders created / freed | 6,421 / **958** | 9,499 / 9,086 |
| stopped (destroyed) item pathfinders alive at the end | **5,465** (grew all run) | 423 (flat 94-847) |
| handler calls on them, per minute (last minutes) | **~450k** | 32-91k |
| handler time on them, whole window (incl. nested work) | 124.7 s | 18.3 s |
| ticks/s (probe overhead ~5 %) | 12.61 | 15.26 |

So the zombies are destroyed item pathfinders: the generational collector frees their userdata late (old garbage until a
major), and they keep listening. The incremental collector has the same leftovers, only ~5-10x fewer.

**Fix (a), in the hook instead of the ACE fix mod** (Lua cannot clear the destinations): `pf_zombie_fix=1`. A pathfinder Lua
`destroy()`ed (A*, or an item pathfinder's own A*, checked by vtable and `enabled_ == 0`) goes into a set; the handler
`0xBA5ED0` returns at once for it (nobody searches with it again: stopped and unregistered). It leaves the set at its
destructor, and if Lua re-arms it (`start` `0xB4F760`, `add_destination` `0xB39070`, `set_source` `0xB4D710`, or it is found
enabled again), its entity destinations' regions are rebuilt first (`0xBA67A0`, what the skipped calls would have done).
Counters per minute in hook.log (marked / skipped / revived / freed / not recognised).

### (b) Userdata age K (lgc.c, `RADIANT_LUA_GCUDATAAGE`, hook `lua_gc_udage`; default 4, 2 = 5.5 = before)
A userdata now stays young for K young collections instead of two: new -> survival -> `G_USURV2` .. -> old1 (lgc.h ages
7..12, userdata only; `isold` = old0..touched2). Segment B gets K young regions (`ucohort[]` region starts between
`usurvival` and `uold1`; youngcollection sweeps them in order and shifts the starts; the separation keeps them valid when it
removes a region's first object). Young collections sweep and separate all K regions, so a luabind object that dies within
~4 collections (~5-6 s at the 12 MB nursery) is finalized by a young collection, not by the next major.

Why more than the ages: 5.5's invariant (an old object that is not visited again never points to a young one) holds because
every object is old after two collections, exactly as long as touched1/touched2, registry cards 1/2 and the old1 re-mark
last. With K > 2 a userdata can outlive those, so whatever holds a userdata that will still be young after this collection
(`ustays`) is visited again:
- an old table or C closure traversed in a young collection: touched1 again (`genlink` now also for closures); weak tables
  too (their dead entries must be cleared), the fully weak ones by an extra scan;
- a closed upvalue at `markold` (nothing visits it again): the userdata becomes old0 (5.5's forward barrier);
- the registry: a dirty card / the hash part holding one stays dirty; if the registry itself was traversed whole, the
  cards of such slots are dirtied (`gen_regkeep`).
Threads are always traversed; udata, protos and strings cannot hold userdata. With K = 2 every new branch is skipped.

Tests: difftest t16 (young userdata held only by holders that turn old while they are still young: an old table, an old
weak-value table, registry refs, young C closures via a new `cbox` C helper, Lua closure upvalues; ids read back through
env tables, finalized once, weak entries cleared), checker rule AGE (stage ages only on userdata and below K), partition
order incl. the cohort starts, self-test 9 (the holder rules off). Matrix (`run_matrix.ps1`, new configs K2 and K8): normal /
gen_off / gen_I 0 differences, A/B/D/F/K2/K8/R 0 behaviour differences, 0 violations, 17/17 self-tests caught.

### In game with both zombie fixes (2026-11-17 evening, 15 min hands-off; base game from the earlier runs on the same saves)
| | 100 base | 100 ours | 100 gen | 200 base | 200 ours | 200 gen |
|---|---|---|---|---|---|---|
| ticks/s | 15.31 | **16.46** | 16.08 | 12.71 | 16.06 | **16.08** |
| game updates >= 100 ms | 217 | **150** | 169 | 202 | **259** | 320 |
| frames > 66 ms | 20.5 % | **19.1 %** | 25.8 % | 16.1 % | 12.7 % | 12.8 % |
| GC pauses avg / max | 192 / 448 | **42 / 95** | young 63 / 97 | 237 / 558 | 60 / 129 | young 76 / 109 |
| process private peak | - | **7.1 GB** | 8.8 GB | - | **8.1 GB** | 11.6 GB |

Runs 20261117_194458 / 192630 / 190805 / 184943 (ours = incremental + `pf_zombie_fix=1`, gen = gen + userdata age 4 +
`pf_zombie_fix=1`; both `door_frc=1`, ACE fix mod). The zombie fixes closed the 200-save gap (gen 12.74 -> 16.08, +26 %),
but gen does not win: a tie on 200, behind on 100 (its earlier 100-save win predates the ACE fix mod and door-filter fix),
more medium stutters, +1.7 / +3.4 GB memory. **Stays opt-in.** The fix is clean with both collectors (0 asserts); with the
incremental one it skipped 239k handler calls (no measurable speed change), with gen 4.7 M.

Where gen's cost is (200 save): young collections avg 76 ms (markold 20.8, mark 16.6, separation 15.7, sweep A 12.1, sweep
udata 8.9; userdata age 4 added ~14 ms over age 2), 677 per 15 min. Memory: the base after each major grows (1.12 -> 1.66
-> 1.93 -> 2.02 GB): every major separates 4.6-7.4 M userdata that became old and died since the previous one (~30k/s,
luabind objects living longer than ~5 s), finalized over the next minutes but freed only by the following major (~600-700
MB carried at any time). Freeing them right after their finalizer was rejected: 5.1 keeps such userdata as weak keys, so
Lua code can obtain one through `pairs` before its finalizer runs and store it without a barrier (black into black) -
freeing it at a young collection would leave a dangling reference.

### Shorter young collections (commit 355b708)
1. `markold` from an **old1 list** (`Old1Vec`): every way an object gets age old1 inside a list pushes it (young sweeps,
   upvalues relinked as old1, finalized old1 userdata relinked at the head); emptied when minor mode is entered or left;
   the walks stay as the fallback when the list cannot grow. Debug builds re-walk both segments after it: any old1 left =
   GENCHECK OLD1MISS (self-test 10 leaves userdata out of the list: caught, 279 / 585 objects).
2. **Registry cards of 1 slot** (were 16; ~46k dirty cards = ~737k slots re-marked per young collection, nearly all old
   values checked at a cache miss each), dirty cards found 8 bytes at a time. Also shortens the incremental collector's
   atomic() (same cards).
3. **Prefetch** for young separations (the incremental collector's hints: creation log + the last young walk's
   survivors) and for the young userdata sweep (the separation's kept list is exactly its visiting order).
Matrix: 0 behaviour diffs in every config, 0 violations, 19/19 self-tests caught.

In game (run 20261117_200936, 200 save, 15 min, same settings as genfix_200): **young collections 76 -> 36 ms avg** (max 109
-> 88; markold 20.8 -> 1.7, separation 15.7 -> 3.9, userdata sweep 8.9 -> 3.0, mark 16.6 -> 13.0 with registry slots
re-marked 789k -> 127k per collection; sweep A unchanged 11.7). **16.53 ticks/s** (gen before 16.08, ours 16.06, base 12.71),
game updates >= 100 ms 124 (gen before 320, ours 259), frames > 66 ms 13.4 % (ours 12.7 %), 0 asserts. Memory unchanged
(private peak 11.7 GB, Lua server peak 3.5 GB): next, one settings run (majors at 20 % promotion + 24 MB nursery).

Settings run (20261117_202821, `lua_gc_minormajor=20`, `lua_gc_nursery_kb=24576`, otherwise the same): 16.54 ticks/s (16.53),
updates >= 100 ms 137 (124), frames > 66 ms 11.8 % (13.4 %; ours 12.7 %), young collections 342 x 67 ms (629 x 36 ms: same
total), majors 6 (sweep-to-old count), **private peak 10.2 GB (11.7), Lua server peak 2.7 GB (3.5)**. Both settings kept
(the user agreed to this one settings run only). Still ~2 GB above the incremental collector (8.1 / 1.7 GB): the base after a
major still grows (1.31 -> 1.76 GB in 15 min) with each major's dead generation (up to 5 M userdata). Next GC item: finalize
that backlog faster.

### Overnight settings / build runs (2026-11-17 night, 200 save, 15 min hands-off, user asleep and OK with extra runs)
| run | collector | ticks/s | updates >= 100 ms | frames > 66 ms | pauses (count x avg, max) | majors | private peak | Lua server peak |
|---|---|---|---|---|---|---|---|---|
| base_200 (10:08) | base game | 12.71 | 202 | 16.1 % | 237 / 558 avg / max | - | - | - |
| oursfix_200 (19:08) | incremental, 16-slot cards | 16.06 | 259 | 12.7 % | atomic 122 x 60.5, 129 | - | 8.1 GB | 1.7 GB |
| oursnew_200 | incremental, 1-slot cards (355b708) | 15.69 | 305 | 17.3 % | atomic 126 x 57.5, 106 | - | 8.2 GB | 1.9 GB |
| ourspgo_200 | same build, PGO | 16.13 | 278 | 10.4 % | atomic 131 x 59.4, 109 | - | 8.2 GB | 1.9 GB |
| genmem_200 (20:28) | gen, majors 20 %, nursery 24 MB, K 4 | **16.54** | **137** | 11.8 % | young 342 x 67, 97 | 6 | 10.2 GB | 2.7 GB |
| genmm10_200 | gen, majors **10 %** | 16.35 | 170 | 12.2 % | young 286 x 69, 99 | 10 | **9.5 GB** | 2.4 GB |
| genk3_200 | gen, userdata age **3** | 16.29 | 160 | 13.3 % | young 360 x 59, 93 | 6 | 10.3 GB | 2.7 GB |

Runs 20261117_213423 / 215244 / 205622 / 211444 (all `pf_zombie_fix=1`, `door_frc=1`). Verdicts:
- **Gen settings stay** majors 20 % / nursery 24 MB / userdata age 4. Majors at 10 % save 0.7 GB for -1.2 % speed and more
  medium stutters (a memory knob, not the default); age 3 is slower and saves nothing.
- The 1-slot cards shorten the incremental collector's atomic() max 129 -> 106 ms (avg 60 -> 58). oursnew's 15.69 is a low
  run (ours on this save: 16.23 / 16.29 / 16.06 / 15.69 = 16.07 avg, ~4 % spread); its frames > 66 ms 17.3 % also stands out.
- PGO (normal flavour, trained offline with lua_difftest): 16.13 vs the same build's 15.69, vs ours' average 16.07 = within
  noise on this save; frames > 66 ms the best of all runs (10.4 %). Decided by the 100-save run in the next batch.

**Destination region rebuild probe** (run 20261117_221059, gen + `pf_zombie=1`, 600 s; probe cost: 16.15 t/s): 761k
rebuilds of A* destination regions (0xBA67A0) in the measured minutes, 75.8 s = ~13 % of the server thread. 625k of them
(82 %, 37.2 s = ~6.5 % of the server thread) rebuilt an entity whose region had already been rebuilt in the same server
iteration (by another pathfinder listening to the same entity). The count climbs from 10k to 147k per minute and falls again
(late minutes: many cheap repeats). Sharing needs the region's inputs: target entity (dst+0x90) **and** the mover
(dst+0x80, the nav filter 0x65DAF0 depends on it), so the cache key is (entity, mover's nav filter, iteration). Roadmap
item for the multithreading section's prep.

### Section end (2026-11-17/18 night, batches 2 + 3; 15 min hands-off, `pf_zombie_fix=1`, `door_frc=1`)
100 save (runs 20261117_225239 / 232915 / 231056, 20261118_002457 / 004316):
| | 100 base | 100 ours (incremental, 1-slot cards) | 100 ours + PGO | 100 gen (best settings) |
|---|---|---|---|---|
| ticks/s per run | 15.31 | 16.70 (evening 16.46) | 16.99 / 16.63 | 16.19 / **17.09** |
| ticks/s average | 15.31 | 16.58 | **16.81** | 16.64 |
| game updates >= 100 ms | 217 | 114 (150) | 122 / 149 | **103 / 81** |
| frames > 66 ms | 20.5 % | 20.2 % (19.1 %) | 16.9 % / 21.0 % | 25.6 % / 17.2 % |
| Lua update ms / tick | - | 14.42 | 13.72 / 14.07 | 13.09 / **11.07** |
| A* job ms / tick | - | 26.1 | 25.6 / 26.6 | 32.1 / 26.3 |
| process private peak | - | **7.1 GB** | 7.1 GB | 8.4 / 8.6 GB |
| Lua server peak | - | **1.85 GB** | 1.85 GB | 2.0 / 2.2 GB |

200 save: base 12.71, ours 16.07 average of 4 runs (16.23 / 16.29 / 16.06 / 15.69), ours + PGO 16.13, gen best settings
**16.54** / 16.53 (table above).

Verdicts:
- **Gen**: on par or ahead on speed (100: 16.64 vs 16.58 average, 200: 16.54 vs 16.07 = +2.9 %), clearly fewer long Lua
  updates (100: 81-103 vs 114-150), +1.3-1.5 GB process memory on the 100 save, +2 GB on the 200 save. The 100-save
  ticks/s spread is large (gen 16.08-17.09): the first two gen runs carried +4-6 ms per tick of A* job time (ItemFinder
  and the other jobs equal), the third did not (26.3 ms, like ours), so that gap is run-to-run variation in path demand,
  not the collector. **Stays opt-in** (default switch only with the user, after a play test).
- **Native profile pair** (100 save, 600 s, `native_prof=3`; runs 20261118_010134 gen 15.78 t/s / 011456 ours 16.33 t/s;
  the gen run showed the A* job gap again, 32.7 vs 27.3 ms per tick): the difference is **destination-region building at
  pathfinder construction**, `B39070` (AddDestination, from Lua via luabind) -> ctor `BA3AD0` -> StartTracking `BA87A0` ->
  `BA67A0` -> nav filter `65DAF0`: **25.4 % of the server thread in gen vs 14.8 % in ours** (cube conversion `34ECC0` self
  9.2 vs 5.5 %, iterator `36C420` incl 21.6 vs 12.8 %). AI thinking (`start_thinking` 34.6 vs 23.8 %) runs more item
  searches: the Lua profile's biggest increases are building-material collection (`collect_building_material`,
  `material_to_filter_fn_for_pickup`, `find_reachable_entity_type`, ACE `find_best_reachable_entity_by_type`), i.e. the
  colony was in a material-hauling phase for more of the window. This is a different workload (colony state), not a
  slower collector; how often a run lands in that phase decides the 100-save gen numbers. The change-handler path
  (`BA5ED0`) is not in the top 250 on this save: the destination rebuild cost is construction, not tracking.
- **PGO**: +1.4 % on the 100 save (average of 2 vs 2), +0.4 % on the 200 save vs ours' average: within noise. Slow frames
  mixed (16.9 / 21.0 % vs 20.2 %). Not adopted as the default; `build_pgo` stays as an option.

Verify run (20261117_223922, 200 save, `cube_round_fix=2`, `region_iter_fix=2`, 600 s): **6.1 billion cube conversions
and 337 M region iterator steps compared against the engine, 0 mismatches**; 2.18 M filter calls, none over 1024 cubes;
1,043 iterator steps came from other callers (engine step used).

In-run A/B, 200 save, 60 s periods, 8 paired blocks over 900 s:
- **`cube_round_fix`** (run 20261117_234819): **-2.91 ms server time per tick (+- 1.19), +0.75 ticks/s (+- 0.21, ~+4.7 %)**:
  ON IS FASTER beyond the 95 % interval. The saving is in the Lua update (21.2 vs 23.4 ms per tick): the destination
  rebuilds run inside entity-change handlers that Lua triggers.
- **`region_iter_fix`** on top of it (run 20261118_000638, cube fix on in both periods): +0.84 ms (+- 3.19), +0.04 ticks/s
  (+- 0.42): **no significant difference**. Once the conversion is cheap the iterator's earlier-cube test costs little.
  Stays off. Whole-run numbers with the cube fix on: 16.23 and 16.82 ticks/s (ours' average 16.07), frames > 66 ms 6.8 %
  in the second run (the best of all runs).

## Process (agreed: no mistakes)

1. **Measure** (now): lifetime probe build (`build_lua.cmd life`, `RADIANT_LUA_GCLIFE`) in a hands-off benchmark: births/s by
   type, MB/s, lifetime histogram, sampled live objects. Difftest of the probe build: 0 differences.
2. **Reference sources**: Lua 5.5.1 (incremental majors) and 5.4.9 (`lgc.c`), read-only, download needs the user's OK.
3. **Design v2** with the numbers: nursery size, trigger policy, strings, ages in headers, barrier sites, major-cycle
   transitions, failure fallback (switch back to incremental at runtime).
4. **Implement behind a switch** (`RADIANT_LUA_GENGC` compile flag + runtime mode, default off).
5. **Invariant checker** (debug build): after every young collection walk the heap: no old→white pointer outside
   touched/grayagain objects, list partitions consistent, ages valid; plus lua_assert on.
6. **Torture tests** (offline): random object graphs, weak tables (k, v, kv), finalizers with resurrection, coroutines and
   open upvalues, metatables changing, string interning under GC, `lua_close` with everything alive. Compared against the
   incremental build: same program results; finalizer *sets* equal (order and timing may differ by design).
7. **Difftest**: behaviour/bytecode sections must stay 0 differences; the GC finalization-order test is expected to differ
   (it measures timing) and gets a gen-mode variant that checks sets instead.
8. **In game**: hands-off benchmark (105 save, then the 200 save) with pause histograms, then the user's play test.

## Player option (1.1, 2026-12-03, branch gen-gc-option-1-1)

User 2026-12-03: "If the lua gc was better but costs more memory I am down to have that as a launcher option if possible
unless that can be an in game settings option". Default OFF; the entry states the memory cost.

**Route: an in-game Settings entry, live, no restart** (not a launcher option). The collector is switched inside the
running Lua DLL (`radiant_gc_setmode`), so a launcher flag would add nothing but a restart, and the in-game entry also
reaches players who start the game without the launcher. Settings > System > "Lua garbage collector": Standard (default)
/ Generational. Note text: fewer long stutters in big towns and about 3 % more game speed, but about 1.5 to 2 GB more
memory, for PCs with 16 GB of RAM or more. Saved in user_settings.json (`stonehearth_expanded_lua_gc`), sent to the hook
at once (GET `.../stonehearth_expanded_hook/luagc/1|0`, brand.h); the hook also reads the saved value at start. Blocked
with an explanation when the loaded Lua DLL has no generational collector (the game's original DLL). In multiplayer only
the PC that runs the game uses it (single player, or the host): a joined client runs no game ticks, so its gate never
opens.

**When it takes effect** (hook `lua_gc_mode.h`, DLL `lgc.c gen_applymode`):
- On: every 10 s the hook's snapshot thread checks the gate - the choice is on and the game runs (>= 200 game ticks in
  total and >= 100 in the last 10 s: not the main menu, a load or a pause) - and calls `radiant_gc_setmode(1)`. Each Lua
  state then enters gen mode at its next GC step on its own thread, on the incremental cycle in progress (no
  stop-the-world mark), if its heap is >= 16 MB. A state made after the latest setmode(1) - the next save's, made while it
  loads - waits for the next one (epoch), so loads stay incremental. Needs `phases=1` (game ticks; the player ini has it).
- Off: `radiant_gc_setmode(0)` at once; each state leaves at its next step through 5.5's minor2inc (an incremental sweep);
  a major cycle in progress just finishes incrementally; nothing changes during a sweep-to-old.
- features.ini `lua_gc_gen`: -1 = the Settings decide (default), 0 / 1 forced (a forced value wins over the page; the
  entry shows what runs). Benchmark runs (`SHEXP_NO_USER_SETTINGS=1`) run Standard unless features.ini forces 1.
  `lua_gc_minormajor` (0 = the DLL default, majors at 20 % heap growth). Nursery 24 MB, userdata age 4: the archive's
  best run 20261117_202821.

**DLL changes vs the archive** (`build_lua.cmd`: the generational code is now in every flavour except `nogen`; off, the
collector is the incremental one, difftest 0 differences):
- Full collection in gen mode (`collectgarbage('collect')`, lua_gc COLLECT, the save's full collection): a full
  incremental collection, then gen mode again through a major cycle that ends in the incremental sweep-to-old, instead of
  entergen's second stop-the-world mark + sweep-to-old (keeps save_gc_lazy's deferred sweep). Consequence for tests: right
  after a full collection the next cycle is a major one, so the difftest's minor-mode phases (t13, t15, t16) add
  `collectgarbage('step', 1000000)` after their `collect` - without it self-tests 3 and 7 at nursery 16 were not caught.
- Fix found by the merged [sepsweep] battery (chunk d): a finalizer that runs `collectgarbage('collect')` while
  gen_finalize runs a young collection's finalizers left minor mode in the middle of that loop; the next finalizers and
  young step then ran on a heap in incremental state (gendebug: lua_assert in youngcollection). gen_finalize now stops
  after a finalizer that left minor mode, and gen_step returns (the major cycle luaC_fullgc set up runs next).
- Item 21's sepsweep stays independent: it is incremental-only (`sep_begin` returns OFF in gen mode); its header bits 4
  (SEPDECIDEDBIT) and 7 (SEPGCBIT) are set only on dead userdata in its own sweeps, the gen ages live in the separate
  `gcage` byte: no clash (matrix gen_Isep, FS, FRS).
- Checker: `build_lua.cmd gendebug` = sepsweep's restored GCCHECK heap checker (end of every atomic() and sweep) + GENCHECK
  after every young collection (old->young outside touched / dirty cards / flagged hash part, ages, list partitions,
  old1 list), shared helpers, one abort path (`luai_gcabort`, exit 3).
- radiant_gcstats v5: heap peak, gen mode entered / left per state; pause counters include young collections.

**Summary rows** (hook summary, every run): `lua_gc_gen_available / _choice / _source` (s = Settings, f = features.ini,
b = benchmark run) `/ _mode_now / _on_s`, then per `server` and `client` state: `_young`, `_young_ms_avg / _max`,
`_atomics`, `_atomic_ms_max`, `_sweep2old_steps`, `_sweep2old_ms_max`, `_pause_ms_max`, `_heap_peak_mb`, `_heap_now_mb`,
`_entered`, `_left`. hook.log: "Lua garbage collector: GENERATIONAL - each Lua state switches at its next GC step" /
"Standard - ...".

**Offline tests 2026-12-03** (details: `hook\lua51\test\RESULTS.md`, "Gen GC as a player option"): run_matrix.ps1 `ALL
OK` - every incremental config (incl. item 21's sepsweep and the gendebug build with gen mode off) 0 differences vs the
original DLL; 11 gen configs incl. the player's switch flipped every 64 / 512 KB (with and without sepsweep) 0
non-GC-timing differences and no checker line; all 26 self-tests caught; genswitch_test (the hook's call sequence) PASS,
its mutants FAIL. Hook side: lua_gc_mode_test 33 checks, 9 mutants fail; settings harness (tools\settings_harness: the
entry, its texts, blocked without our DLL, live send); `shexp_payload --check-features`; `make_smod_diffs -Check`.

**In-game check still needed** (the coordinator's slot; nothing here was run in the game):
1. `bench_run` on the 200 save at 4x with features.ini `lua_gc_gen=1` (benchmark runs ignore the Settings) vs main's
   latest 200 / 4x set and the base game: ticks/s, process memory (peak and at 15 min), frames >= 66 ms, lua_update_max,
   and the `lua_gc_gen_server_*` rows (entered 1, left 0, young_ms_max, pause_ms_max, heap_peak_mb). The archive's 200 save
   result (16.54 vs 16.07 ticks/s, +1.3-2 GB) is the reference; a memory curve still growing at 15 min is a stop.
2. One run with the setting OFF (default) on this branch vs main: the generational code is compiled into the default DLL
   now, so its cost when off must be nil (offline micro-benchmark: within noise).
3. A short live check: Settings > System > "Lua garbage collector" -> Generational while a game runs: hook.log
   "GENERATIONAL" and within 10 s `entered` > 0; back to Standard: `left` > 0, no stall; a save loaded while on stays
   incremental during the load.
   **DONE 2026-12-04 (tools\gengc_live_test.ps1, main 7e65a77; 200 save copy, main 8fcc235 + hook build of main):** the
   script picks the entry in the real Settings window (System tab, row label, OK) and reads hook.log, the hook's `luagc`
   reply, user_settings.json and summary.txt. Results (runs\_gengc_live\20261204_062802 reload with Generational,
   20261204_063645 reload with Standard): the page's choice reaches the hook at once and the server state switches
   within ~1 s (`entered gen mode 1`, then `mode minor`); Standard leaves at once (`left 1`, `mode incremental`); game
   time ran 48 s in 51 s and 53 s in 59 s of wall time (no stall); the setting is saved (`stonehearth_expanded_lua_gc`
   true / false) and survives a reload, and a save loaded with Generational on comes back in gen mode (`mode minor`).
   Pauses: young collections max 91 ms, pause max 95 ms (Standard reload run; 202 ms once in the run with 3 entries).
   Memory at the 50 s mark: private 7,015 MB gen vs 7,260 MB Standard (too short to compare; benchmark step 1 decides).
   **One script error after the in-game reload, in BOTH runs, same stack:** the citizen_equipment mod (Workshop, not
   ours) `equipment_policy.lua:299 available_item` from `item_lost` ('invalid reference in native get_id') when the
   save is loaded again inside a running game. It comes with Standard as well, so the GC mode is not the cause; the
   test now names it as known and fails on any other error. The other FAILs of the two runs were test faults, fixed:
   the quoted game-time reply, the error filter, and the expectation of a `gen state` line for a new state after a
   reload with Standard (the hook prints that line only for states that ran gen collections). Steps 1 and 2 (benchmark
   runs) are still open.
