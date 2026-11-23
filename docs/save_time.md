# Save time: where a save's 4 s go and what to fix

Branch `server-phases` (worktree `C:\Dev\StonehearthPerf-phys`), 2026-11-19. Question (memory-section chat): a save at
200 hearthlings freezes the game for ~4 s (run `savetime_200` = `20261119_074959`: two saves through the save menu's own
`radiant:client:save_game`, one server iteration of 3,724 / 4,006 ms each, nearly all in the messages phase, `Starting
save.` -> `Saved.` 3.67 / 3.97 s in stonehearth.log, the UI saw 4.1 / 4.4 s). With autosave on (interval 30) that is a
4 s freeze every 30 minutes. Goal: exact speed-ups (identical save file, or identical content when loaded).

## 1. The save path (decompile)

`Simulation::Save 0x77F200` (logs `Starting save.` / `Saved.`), on the server thread inside the messages phase:

| step | code | what |
|---|---|---|
| pre | `0xC74750(host, "radiant:save")` | Lua event `radiant:save`; in the base game only stonehearth's build undo manager listens (clears its undo stack) |
| full GC | ScriptHost `0xC5DB90` | `lua_gc(L, 8)` (resume), `lua_gc(L, LUA_GCCOLLECT)`, `lua_gc(L, 8, 1)` (suspend again) = `luaC_fullgc` |
| mid | | save folder path, save id check (`0x2C8440`) |
| store | `dm::Store::Save 0x40FD40` | `server_state.bin`: `_sopen(_O_WRONLY|_O_CREAT|_O_TRUNC|_O_BINARY)`, protobuf `FileOutputStream` + `CodedOutputStream`; a `Protocol::Store` header; `0x40FF20` the "alloced objects" Update message (store+0x1160); `0x410BE0` all object ids (store+0x10F0 set) sorted, then per object `0x410F30`: one reused `Protocol::Object`, `Object::SaveObject 0x432D90` (mode 1 = store: id, type, timestamp, then the type's SaveValue), `ByteSize`, fixed32 size + `SerializeWithCachedSizes`; then flush + `_close` |
| metadata | `0x780670` | `server_metadata.json` (22 KB) |

No compression anywhere. The byte stream goes through protobuf's `CopyingOutputStreamAdaptor` with its default 8 KB
block (`0x13B5770`: block size 0x2000) -> `CopyingFileOutputStream::Write 0x13C8990` -> CRT `_write`: ~22,000 writes.
Write errors are not checked by `0x40FD40` (it returns success after `_close` regardless).

DataStores (`radiant::om::DataStore`, type 1004) hold their Lua data in a `Boxed<lua::DataObject>`; its SaveValue
(`lua::DataObject::SaveValue 0xE24630`) in mode 1 always re-encodes: `0x7BDC50` (marshaller, mode 0 = store) +
`0x7C85E0` -> `convert_saved_variables 0x7BE680`, a recursive converter over luabind objects (every key / value a
registry reference: `lua_rawgeti(LUA_REGISTRYINDEX, ref)` + `luaL_unref`). Mode 2 (streaming to the client) has a cache
at DataObject+0x60 / dirty flag +0x98; mode 1 never uses it (and `dobj_cache_drop=2` drops it anyway).

## 2. What is in the file (offline parse, `savestat.cpp`, the 080134 test save, 179 MB)

Layout: fixed32 size + `Protocol::Store` header (13 B), fixed32 size + alloced-objects message (2.3 MB), fixed32 count,
then per object fixed32 size + `Protocol::Object` (field 1 id, 2 timestamp, 4 type, 3 value). **1,431,835 objects.**

| type | class | objects | MB |
|---|---|---|---|
| 5 | `dm::Boxed<T>` | 1,086,234 | 117.8 |
| | of which `Boxed<lua::DataObject>` (value field 205 = the DataStore's Lua data) | 114,533 | **91.2** (avg 835 B, max 6.5 MB) |
| | other Boxed values (field 101: 393k / 11.8 MB, 100: 220k / 3.8 MB, 102: 143k / 2.4 MB, 8: 116k / 2.1 MB, 104: 40k / 4.4 MB, ...) | 971,701 | 26.6 |
| 1004 | `om::DataStore` | 114,533 | 12.7 |
| 2 | (Map) | 72,448 | 5.9 |
| 1026 | `Boxed<Region3f>` | 10,768 | 5.5 |
| 7, 1009, 1017, 1024, 1001, ... | | | < 4.3 each |

Half of the file is the Lua `_sv` data of the 114.5k DataStores (one per Lua controller).

## 3. Writing the bytes is cheap (offline benchmark, `writebench.cpp`, the same 171 MB on the same drive)

| | writes | write time | `_close` |
|---|---|---|---|
| engine way: 8 KB chunks | 21,857 | 86 ms | 0.1 ms |
| 1 MB chunks | 171 | 35 ms | 0.1 ms |
| memcpy of the whole file (cost of handing it to a writer thread) | | 7 ms | |

So the disk part is ~2 % of the freeze: a 1 MB stream block saves ~50 ms, a background writer ~90 ms. The 4 s are the
full GC and the per-object encoding (split in section 6).

## 4. Profiler (`save_prof=1`, `native\hook\save_prof.h`, off by default, observe only)

Hooks the steps above (the save hook goes live last). Per save -> `save_prof.tsv` + hook.log: time per step (pre,
full GC, mid, open, index, objects, flush + close, metadata); inside "objects": SaveObject time per object type and per
C++ class (vtable + RTTI name), file writes (calls, bytes, time); store object count at save start / before / after the
GC (= how many objects the GC removes from the save); Lua heap + collector state before / after the GC. With
`native_prof=2`: the server thread's stacks during the save, tagged with the step -> `save_stacks_<n>.tsv`;
`tools\save_prof_report.ps1 -RunDir <run>` names them (engine: Ghidra index, Lua: the dev Lua's .map).

## 5. Is the full GC needed for an identical save?

Yes, for the same content. dm objects referenced only from dead Lua values (luabind userdata holding a shared_ptr) are
released by the userdata finalizers (`__gc`) the full GC runs; without it they stay in the store and are written (more
objects, loaded back as orphans). The profile run counts how many it removes.

What can change without changing the content: `luaC_fullgc` (Lua 5.1) does (a) a sweep of the whole heap to reset
marks (when the collector is in pause / propagate; finishes the pending sweep otherwise), (b) a full mark + atomic
(separates the dead userdata), (c) a second sweep of the whole heap that frees the dead objects, (d) the finalizers.
Only (b) and (d) decide what is saved; (c) only returns memory. Running the finalizers right after (b) and leaving (c) to
the incremental collector after the save frees exactly the same objects before the store is written - a GC-timing
change (same logic, different timing: switch, off by default). Its size: ~0.3-0.35 s per save (section 6).

**Built: `save_gc_lazy`** (commits 38171d6 + 1ce32fe). `lgc.c luaC_fullgc` with `luai_fullgc_lazy` (export
`radiant_fullgc_lazy`; the hook sets it only around the full GC of `Simulation::Save`): reset / pending sweep + mark +
atomic as before, then every finalizer (`GCTM`, same order), return in `GCSsweepstring`; the engine's idle GC steps do
the sweep later. `save_gc_lazy=1` every save, `2` every other save (odd = lazy). Needs our Lua dll (the game's original
has no export -> logged, off). Offline test `native\lua51\test\fullgc_lazy_test.cpp`: two Lua states, same deterministic
graph (tables, finalized userdata incl. resurrection, weak keys / values), the collector stepped 0 .. 60,000 steps first
(full GC hit in pause 12, propagate 81, sweep 3 of the 96 cases), full GC the engine's way (gate open / COLLECT / gate
closed), a second round straight from the lazy end state: finalizer order, surviving ids, weak values and the heap
size after the deferred sweep (minus the string table / concat buffer that `checkSizes` resizes at the sweep's end, which
now comes later) identical in all 96 cases; the mutation (finalizers skipped) fails 96/96.

ACE: its save menu (`ui\game\save_view\save_view.js`) calls `radiant:client:save_game` directly; the pre-save call chain
(`stonehearth_ace:save_game_command` -> `ace_pre_save_command`) is commented out ("deprecated ... causing instability").
So the test saves (the same call) time what a player's save / autosave costs.

## 6. Where the 4 s go (profile run saveprof_200 `20261119_110451`, 200 save, 4 saves 140 s apart)

`save_prof=1`, `native_prof=2` (server-thread stacks, ~1 ms), `save_gc_lazy=2` (saves 1 + 3 lazy), our Lua dll. 0
asserts; `Starting save.` -> `Saved.` in stonehearth.log matches the hook's totals.

| ms | save 1 (lazy) | save 2 | save 3 (lazy) | save 4 |
|---|---|---|---|---|
| **total** (`Simulation::Save`) | **3,450** | **3,993** | **3,698** | **4,086** |
| full GC | 814 | 1,307 | 926 | 1,478 |
| collector phase when the save came | finalize | propagate | finalize | propagate |
| index (alloced message + sorted ids) | 47 | 48 | 49 | 46 |
| objects | 2,588 | 2,636 | 2,721 | 2,560 |
| - SaveObject (build each `Protocol::Object`) | 1,666 | 1,709 | 1,760 | 1,701 |
| -- of it `Boxed<lua::DataObject>` (DataStore Lua data) | 1,320 | 1,355 | 1,394 | 1,341 |
| -- of it StringMap / NumberMap / Point3Map (Lua values too) | 173 | 176 | 183 | 189 |
| - ByteSize + serialize + Clear + id lookup ("serialize_rest") | 813 | 824 | 846 | 755 |
| - file writes (21k x 8 KB `_write`) | 109 | 104 | 115 | 104 |
| metadata, open, close, pre event | ~2 | ~2 | ~2 | ~2 |
| objects written | 1,367,951 | 1,394,272 | 1,425,797 | 1,341,767 |
| store objects the full GC removed | 7,482 | 8,143 | 10,192 | **121,245** |
| Lua heap before -> after the GC (MB) | 1282 -> 1282 | 1347 -> 1192 | 1325 -> 1325 | 1408 -> 1234 |

(The SaveObject hook costs ~2 QPC reads per object, so "objects" carries maybe 50-100 ms of profiler overhead.)

**Full GC** (stack samples, save 2 / save 4): the sweeps ~49 % (~0.64 / 0.72 s), the mark ~30 % (~0.41 s), the
finalizers (`GCTM`, luabind `__gc` -> engine finalize 0x10D9F00) 15-19 % (0.2-0.28 s), atomic ~4 %. Saves 2 + 4 came
while the collector was mid-mark, so `luaC_fullgc` swept twice (reset sweep + final sweep); saves 1 + 3 came in its
finalize phase (no reset sweep) and, being lazy, skipped the final sweep -> no sweep at all. So the lazy gain is the
final sweep alone: about half of the measured sweep time, **~0.3-0.35 s per save** (the 0.5 s difference between the
lazy and normal saves here also contains the reset sweep the lazy saves didn't need by luck of the phase).

The GC is needed (section 5): it removed 7.5-10k store objects normally and **121k (8 %) at save 4** (~15k DataStores
the Lua side had dropped) - without it those would be written into the save.

No hitch from the deferred sweep: the engine's idle GC per 10 s after the lazy saves (41-291 ms) is in the same range
as after the normal ones (124-313 ms), and the big single idle-GC iterations (80-200 ms, atomic / finalizer steps of
the incremental collector) show up every 10-20 s throughout the run, after normal and lazy saves alike. The heap is
freed later, but never higher than before the save.

**Lua data encoding** (~1.5 s, 85 % of SaveObject; `0x7C85E0` -> `convert_saved_variables 0x7BE680` ->
`0x7C5E50` per table): luabind registry references ~30 % (`luaL_ref` 19 %, `luaL_unref` 10 %; each = freelist
`lua_rawgeti` + `lua_rawseti` pairs; one per key and value read through luabind objects), luabind type checks
(`object_cast` attempts, `cast_failed` 0x7C8980) ~15 %, table reads (`luaV_gettable`, `luaH_getnum` / `luaH_get`)
~15 %, protobuf message building + strings + malloc the rest.

**serialize_rest** (~0.8 s): protobuf serialize `0x13B5350` ~38 %, ByteSize ~15 % (direct; 29 % incl.), Clear ~12 %,
the id -> object lookup in the store (`sparsehash 0x3EED00`) 12-22 % (~0.1-0.18 s).

## 7. Fix plan (ranked)

| # | fix | class | gain / save (200) | effort |
|---|---|---|---|---|
| 1 | **Serialize + write on a worker thread** (built: `save_async`, section 10): the server thread still builds each `Protocol::Object` (SaveObject needs Lua + store), then swaps it into a pooled message on a bounded queue; a worker does ByteSize, the fixed32 size, serialize to the `CodedOutputStream` and Clear; flush / close wait for the worker. Same bytes, same order. | exact | ~0.65-0.75 s (serialize + ByteSize + Clear + writes); **measured -0.68 s** with fast_ref, after losing +0.21 s to a cold message pool (section 11); **-0.71 s together with fast_ref on main + Chromium 156** (section 11c) | medium (hook 0x410F30 + the stream hand-over; byte-compare against a normal save of the same state in an offline harness) |
| 2 | **Native Lua-data encoder** for mode 1 (store): walk the table on the raw stack (`lua_next`, same order), primitives and nested tables directly into the same `Protocol::LuaObject` messages, the engine's own code only for userdata values; verify mode encodes both ways and compares the serialized bytes of every object. | exact | ~0.8-1.1 s of the ~1.5 s | high (decompile 0x7BE680 / 0x7C5E50 / 0x7C85E0 to the last detail; verify run) |
| 3 | **Faster `luaL_ref` / `luaL_unref`** in our Lua dll: same freelist algorithm and ref numbers, direct on the registry table instead of 4-5 API calls each. Also every luabind object in normal play. **Built: `fast_ref`** (section 9). | exact (same state) | ~0.2-0.3 s (less if 2 lands); **measured ~0.29 s** (section 11) | small (Lua dll + differential offline test) |
| 4 | **`save_gc_lazy`** (built, off by default): defer the full GC's final sweep. | GC timing | ~0.3-0.35 s | done; needs the user's OK to default |
| 5 | id lookup prefetch / 1 MB stream block | exact | < 0.1 s each | small; 1 MB block is moot with 1 |

All four together: ~4.0 s -> ~1.7-2.2 s at this town size (GC ~1.0 s, objects ~0.8-1.1 s). The rest is the GC mark
+ finalizers (needed for an identical save) and building the messages.

## 8. Runs

| run | what | result |
|---|---|---|
| savetime_200 `20261119_074959` | 2 saves, timing only | 3.67 / 3.97 s server, 4.1 / 4.4 s UI |
| saveprof_200 `20261119_110451` | `save_prof=1`, `native_prof=2`, `save_gc_lazy=2` (our Lua dll via -LuaDll, restored after), 4 saves: 1 + 3 lazy, 2 + 4 normal | 3.45 / 3.99 / 3.70 / 4.09 s; section 6 |
| saveasync_200 `20261119_130624` | `fast_ref=1`, `save_async=3`, `save_prof=1`, `native_prof=2`, `save_gc_lazy=2` (our Lua dll via -LuaDll, restored after), same 4-save pattern: 1 + 3 lazy GC + save_async verify, 2 + 4 normal GC + save_async | 3.46 / 3.58 / 3.74 / 3.25 s; verify IDENTICAL twice; 0 errors, 0 asserts; section 11 |
| saveasync2_200 `20261119_162724` | the same with the warm pool (601a856) | 3.88 / 3.72 / 3.93 / 4.52 s; verify IDENTICAL twice; 0 asserts; malloc unchanged, +36-74 MB: warm pool dropped (section 11a) |
| saveasync3_200 `20261119_173400` | from **main** (merged build with b1d60b7), **Chromium 156** (ui_host, software frames), v3 = all heap work on the server thread (9e6e0a5) | 3.89 / 4.30 / 4.61 / 3.97 s; verify IDENTICAL twice; 0 asserts; malloc unchanged, server-thread time outside SaveObject 2-3x v1: back to v1 (section 11b) |
| saveA156_200 `20261119_223224` | A/B baseline from **main** f7be667 (save_async v1 merged as ba7673d), Chromium 156: `save_prof=1`, `native_prof=2` only, same 4 saves | 3.69 / 4.13 / 3.76 / 3.98 s; without the full GC 2.64 / 2.70 / 2.79 / 2.73 s; 0 asserts (section 11c) |
| saveB156_200 `20261119_224528` | the same + `fast_ref=1`, `save_async=1` (v1, no verify) | 2.81 / 3.48 / 3.13 / 3.65 s; without the full GC 1.96 / 2.01 / 2.05 / 2.00 s (**-0.71 s**); +2-11 MB; 0 asserts (section 11c) |

**UI: saveprof_200, saveasync_200 and saveasync2_200 ran on the old Chrome 54 UI.** The worktree had no
`native\build\uihost\`, so the hook logged "ShUiHost.exe not found -> keeping Chrome 54". They compare with each other
(all on 54). The user-facing numbers come from runs on Chromium 156, e.g. savetime_200 above (3.7 / 4.0 s). From
16:30 (after saveasync2_200 had started) the worktree's `native\build\uihost` is a junction to main's, so later runs use 156.

## 9. fast_ref (fix 3): `luaL_ref` / `luaL_unref` without the API round trips

luabind holds every `luabind::object` as a registry reference: `luaL_ref` on construction, `lua_rawgeti` to push,
`luaL_unref` on destruction. The original (lauxlib.c) does it through the public API: `luaL_ref` = `lua_type` +
`lua_rawgeti(t, 0)` + `lua_tointeger` + `lua_rawgeti(t, ref)` + `lua_rawseti(t, 0)` + `lua_rawseti(t, ref)`, i.e. 4 table
lookups, two of them for the free-list key 0 in the registry's hash part (a hash + chain walk each); `luaL_unref` 3
lookups.

`lapi.c luaA_ref / luaA_unref` (used by `luaL_ref` / `luaL_unref` when `luai_fastref` is set): the same algorithm, every
slot looked up once and written through the pointer the lookup returned. Exact because `luaH_getnum` has no side effects
and a store into an existing slot moves no slot, so `luaH_setnum` would return that same pointer; a missing key goes
through `luaH_setnum` (new key / rehash) as before, after which nothing looked up earlier is reused. Same values into
the same slots in the same order with the same barriers (`luaC_barriertslot`, registry cards) -> the same refs and the
same table, including its node layout. `lua_tointeger` semantics for the free-list head kept (a numeric string works).

Switch: `fast_ref=1` (features.ini, off by default) -> the hook calls the export `radiant_fastref(1)` at start. Both paths
are equivalent, so the moment does not matter. Needs our lua-5.1.5.dll (the game's original has no export -> logged, off).

Offline test `native\lua51\test\fastref_test.cpp` (`fastref_test.exe <lua dll> [control|mutate]`): two Lua states, the
same random sequence of 20-50k operations per seed, 16 seeds: refs of every value type (nil -> `LUA_REFNIL`) into the
registry and into a plain table (absolute, `-2`, `-3` indices), unrefs (LIFO like luabind and random), unrefs of
negative refs, a free-list head turned into a numeric string, collector steps in between (the registry black part of the
time), garbage; state A with the original code, B with fast_ref. Compared after every operation: the returned ref;
every ~1000 operations and after a final full GC: both tables in `lua_next` order (= node layout), collector state, heap
bytes, finalizer count, the surviving tracked objects. **Result: 592,000 operations, 0 differences** (`control`, both
original: 0 differences; `mutate`: fails at once). A copy with the barrier on the `t[ref] = value` store removed crashes
the test with heap corruption (0xC0000374) - the test does exercise the barrier path.

Speed (same exe, a 2 M-ref registry with a spread-out free list, luabind-like nested ref + push + unref): **42 ns -> 18 ns**
per ref + push + unref (the push is unchanged). In the save that is the ~0.5 s of `luaL_ref` + `luaL_unref` (section 6)
-> expected ~0.25-0.3 s less per save at 200, plus the same per-reference saving everywhere luabind objects are made
in normal play. **In game (section 11): SaveObject without its malloc time -19 % per object, ~0.29 s per save at
200; 0 errors.**

## 10. save_async (fix 1): ByteSize + serialization + file writes on a worker thread

`native\hook\save_async.h`, switch `save_async` (features.ini, off by default). In game: section 11.

The original per-object writer `dm::Store::WriteObjects 0x410F30(store, CodedOutputStream*, vector<uint32>* ids)`
(called by `Store::Save 0x40FD40` via `0x410BE0`): engine sort of the ids (`0x3ED680`), fixed32 count, then per id with
ONE reused `Protocol::Object`: `Clear 0x6EBF20`, `dm::Object::SaveObject 0x432D90(obj, 1, msg)`, `ByteSizeLong`
(vtable + 0x58), fixed32 size (`0x13B8BF0`), `SerializeWithCachedSizes 0x13B5560(msg, cos)`. An extra per-object
log line when the dm.store log level is > 7 (then save_async calls the original). `Store::Save` then destroys the
CodedOutputStream (back-up) and the FileOutputStream (flush) and closes the file.

`save_async=1`:
- The server thread does the same sort and count, then per id `Clear` + `SaveObject` into a message of its own (a
  pool of `Protocol::Object`s made with the engine's ctor). It hands over only **finished** messages, in batches of 32;
  at most 8 batches are queued, and it waits when the queue is full.
- The worker takes the batches in order. Per message it does `ByteSizeLong`, the fixed32 size and
  `SerializeWithCachedSizes` into the same stream, then `Clear`s it and returns it to the free list. A message above
  4 KB serialized is destroyed instead: a cleared protobuf message keeps its sub-objects.
- The server thread never touches a handed-over message again: it gets it back only from the free list, after the
  worker is done with it. It does not touch the stream until the worker has drained the queue and exited.
- An exception out of SaveObject drains the worker first (RAII). The finished messages still go out, as the original
  had written them before the exception.
- Result: same messages, same serializer, same stream, same order, so the same bytes.

Memory: no file-sized buffer.
- At most ~320 messages exist at once: 256 queued, 32 at the worker, 32 being filled, plus the one in SaveObject.
- Pooled ones hold at most a ~4 KB message's tree each. The original's single reused message holds the biggest
  object's tree, up to 6.5 MB serialized, for the whole save.
- Logged per save: the queue peak (messages and serialized MB, computed exactly from prefix sums of the sizes) and
  the peak private-bytes increase during the save.

`save_async=2` (verify): the server thread writes the real file exactly the original way, serializing each object
right after SaveObject. It then hands the same message to the worker.
- The worker writes it through the engine's own stream classes (FileOutputStream + CodedOutputStream on an engine-CRT
  fd, as Store::Save opens it) into `server_state.bin.async_verify`.
- After the save, a background thread waits until the real file is closed and compares the copy byte for byte with
  the object part of the real file (count + objects = its last N bytes). It logs `IDENTICAL` / `DIFFERENT` with the
  first differing offset, then deletes the copy.
- This checks, on the real save, both claims: the worker's bytes are the original path's bytes, and a message does
  not change after the hand-over. The server thread serialized it at hand-over time, the worker later.

`save_async=3`: odd saves verify, even saves async.

## 11. In game: fast_ref + save_async (saveasync_200 `20261119_130624`)

Same 200 save, same 4-save pattern as saveprof_200 (section 6), both 140 s apart. Saves 1 + 3: lazy GC + save_async
verify (the server thread still serializes, so their object time shows fast_ref with the worker running). Saves 2 + 4:
normal GC + save_async (fast_ref + async). Object counts differ slightly between the runs, so per object as well.

| save | morning (no fix) total / full GC / objects | now total / full GC / objects | objects per object |
|---|---|---|---|
| 1 lazy (now + verify) | 3,450 / 814 / 2,588 ms | 3,462 / 931 / 2,483 ms | 1.89 -> 1.81 us |
| 2 normal (now + async) | 3,993 / 1,307 / 2,636 ms | 3,579 / 1,571 / 1,959 ms | 1.89 -> **1.41 us** |
| 3 lazy (now + verify) | 3,698 / 926 / 2,721 ms | 3,743 / 1,153 / 2,539 ms | 1.91 -> 1.78 us |
| 4 normal (now + async) | 4,086 / 1,478 / 2,560 ms | 3,254 / 1,335 / 1,867 ms | 1.91 -> **1.39 us** |

- **Async saves: the save without its full GC 2.69 / 2.61 s -> 2.01 / 1.92 s, -0.68 s per save (-26 %).** The full GC
  is not touched by either fix; it varies with the collector phase at the save and the heap size (1.36-1.46 GB now,
  1.28-1.41 GB in the morning run).
- **Verify: both IDENTICAL.** Save 1: the worker's copy (171,227,166 bytes) = the real file's last 171,227,166 of
  173,456,271 bytes. Save 3: 175,602,968 of 177,921,044. 0 Lua errors in stonehearth.log, 0 asserts, nothing REFUSED.

save_async per save (hook.log):

| save | server thread | waited for queue space | final wait | worker busy | written | queue peak | messages made / destroyed (> 4 KB) | private bytes at peak |
|---|---|---|---|---|---|---|---|---|
| 1 verify | 2,471 ms | 68 ms | 1.0 ms | 1,018 ms | 163.3 MB | 256 msgs / 6.26 MB | 2,862 / 2,710 | +14.3 MB |
| 2 async | 1,946 ms | 83 ms | 0.8 ms | 1,019 ms | 165.0 MB | 256 msgs / 6.26 MB | 2,890 / 2,718 | +2.8 MB |
| 3 verify | 2,524 ms | 79 ms | 1.2 ms | 1,039 ms | 167.5 MB | 256 msgs / 6.26 MB | 2,885 / 2,720 | +15.3 MB |
| 4 async | 1,854 ms | 83 ms | 0.4 ms | 967 ms | 162.4 MB | 256 msgs / 6.26 MB | 3,111 / 2,792 | +12.9 MB |

Memory: the queue peak is its bound (8 batches x 32), 6.26 MB serialized; at most +15 MB private bytes during the save,
all freed at its end. No file-sized copy.

**SaveObject (stack samples, `save_prof_report.ps1`): fast_ref works, save_async adds malloc.** SaveObject per object
only went 1.22-1.27 -> 1.16-1.19 us (-0.08 s per save). Split by the samples under the CRT `_malloc_base`
(`0x13A320`):

| per 1000 objects (samples) | save 1 | 2 | 3 | 4 |
|---|---|---|---|---|
| SaveObject without malloc, morning -> now | 0.795 -> 0.647 | 0.780 -> 0.639 | 0.774 -> 0.620 | 0.795 -> 0.638 |
| malloc subtree, morning -> now | 0.024 -> 0.139 | 0.039 -> 0.138 | 0.025 -> 0.138 | 0.051 -> 0.154 |

- Without malloc: -19 % (in save 2's ms: 1.17 -> 0.96 us per object, **-0.29 s per save**) = fast_ref. The Lua leaves
  (save 2): `index2adr` 109 -> 42 samples, `lua_rawseti` 67 -> ~0, `lua_rawgeti` 61 -> 35, `luaH_getnum` 119 -> 82,
  plus `luaA_ref` 49.
- malloc x4 (+0.21 s per save), in all 4 saves, so it comes with the worker running, not with fast_ref. All of it in the
  allocations of protobuf members: callers `0x7C5E50 -> 0x6E2080` 38 -> 194 samples (saves 1-4), `-> 0x6E2120` 17 -> 107,
  `0x4344C0 -> 0x4332B0` 5 -> 114, the string fields `0x4332B0 -> 0xE5560` 5 -> 53, `0x7C5E50 -> 0x13C8EC0` new 43.
  The plain std::string temporaries (`0x7CA290 -> 0xE56E0`) stay the same (62 -> 57): **not heap contention but a cold
  message pool.** The original reuses ONE `Protocol::Object`. Clear keeps its sub-messages, repeated elements and
  string buffers, so after a few objects filling it allocates almost nothing. save_async rotates ~2,900 messages per
  save, and 94 % of them are destroyed after holding a > 4 KB object and replaced by an empty one, each of which grows
  its own pool again.

Next (exact, to decide):
1. **Warm pool**: keep big messages instead of destroying every > 4 KB one, up to a budget for the retained total
   (destroy only above it). Expected: malloc back near the morning's, ~+0.2 s on top; the private-bytes line shows the
   cost. Small change + one 4-save run.
2. Protobuf arena per batch (all messages of a batch on one arena, reset after the worker's write): no per-element
   malloc at all. Needs the engine's Arena functions; medium.
3. The server thread waits 68-83 ms per save for queue space (bursts of big objects). 16 batches instead of 8 would
   cost ~6 MB more at peak.

Both fixes together, now: objects ~1.9 s instead of ~2.6 s; the whole save 3.25-3.58 s instead of 3.99-4.09 s (the GC
part varies). With 1 above, ~0.2 s more; with `save_gc_lazy` (user decision), ~0.3 s more.

### 11a. Warm pool (601a856): no gain, more memory (saveasync2_200 `20261119_162724`)

Next step 1 above, tried: each message remembers the biggest size it carried, and is destroyed only above 64 KB, or
above 4 KB while the pool's total is over 4 MB. Same config and 4-save pattern.

- **Verify IDENTICAL twice** (171,441,803 of 173,674,179 bytes; 175,122,929 of 177,428,873).
- Messages made per save 2,862-3,111 -> 834-891, destroyed 2,710-2,792 -> 551-581. Pool high water 10.2 MB (the
  budget only counts messages above 4 KB as removable).
- **malloc inside SaveObject unchanged**: 0.134-0.141 samples per 1000 objects (saveasync_200: 0.138-0.154; morning
  without save_async: 0.024-0.051). So the fresh messages were not the cause.
- **Private bytes +36-74 MB at peak** (was +3-15 MB).
- The whole run was slower than saveasync_200: tick 22.0 vs 19.7 ms, Lua update 18.6 vs 16.7 ms/tick, and the save's
  index step (untouched by either fix) 53-61 vs 46-50 ms, +15-18 %. So these wall times do not compare with saveasync_200.
  Async saves: objects 2,311 / 2,378 ms, SaveObject 1.35-1.49 us per object.

What remains for the extra malloc: the worker did the Clear and the destroying. Clear frees sub-objects (oneof
members), so the server thread's next allocations of those sizes took blocks freed on the other core. The plain
std::string temporaries, of sizes the worker never frees, kept their speed.

**v3 (9e6e0a5): all heap work back on the server thread.** The worker only does ByteSizeLong, the fixed32 size
and the serialization, then records the size behind the message and returns it. The server thread clears it right
before SaveObject (the original's order: Clear, SaveObject, ByteSize, size, serialize, per object). It destroys the
ones that carried more than 4 KB when it takes them back from the free list. Memory as in the first version (each
pooled message holds at most a ~4 KB tree). Clear (~0.1 s, section 6) is back on the server thread. Expected: malloc
back to the morning's ~0.03-0.05, a net ~0.1 s less than the first version. Measured in 11b: it did not.

### 11b. v3 from main (saveasync3_200 `20261119_173400`): no gain; v1 stays

Merged build (main + b1d60b7, main's hook + Lua DLL), Chromium 156 UI host with software frames. Same 4-save pattern.

- **Verify IDENTICAL twice** (170,474,213 of 172,689,746 bytes; 174,517,533 of 176,814,913).
- Private bytes +5.4-17.4 MB at peak, messages made 2,847-2,983 (as v1).
- Samples per 1000 objects (server thread):

| run | SaveObject without malloc | malloc in SaveObject | objects step outside SaveObject (async saves) | of it Clear |
|---|---|---|---|---|
| morning, no fix (110451) | 0.774-0.795 | 0.024-0.051 | 0.384 / 0.366 (incl. serialize) | 0.045 |
| v1 (130624) | 0.620-0.647 | 0.138-0.154 | **0.143 / 0.112** | 0.007 |
| v2 warm pool (162724) | 0.753-0.842 | 0.134-0.141 | 0.199 / 0.181 | 0 |
| v3 (173400) | 0.651-0.759 | 0.140-0.161 | 0.363 / 0.302 | 0.073 / 0.060 |

- malloc is the same in all three designs. Neither fresh messages (v2) nor frees on the other core (v3) are the
  cause. What all three share: the server thread reuses blocks that the worker touched last. ByteSizeLong writes every
  sub-message's cached size, so those cache lines sit modified in the worker's core. Likely cross-core cache traffic.
  A pool policy cannot avoid that.
- v3 puts Clear (0.06-0.07) and the destroying of the big messages back on the server thread: 2-3x v1's time
  outside SaveObject.
- Wall times (async saves): objects 2,641 / 2,406 ms = 1.91 / 1.67 us per object (v1: 1.41 / 1.39), full GC 1,601 /
  1,512 ms. The run was slower overall: tick 20.9 ms (v1 run 19.7), the untouched index step 52.6-55.5 ms (46-50), and
  the UI on 156 renders in software on the CPU. So these totals do not compare with the Chrome 54 runs.

**save_async is back to v1** (5a6cf56's code, plus a comment; this commit). The remaining +0.2 s of malloc stays with
the hand-over. More save time now has to come from fix 2 (native Lua-data encoder), not from save_async tuning.
For the user-facing number on 156, the next run should be v1 from main with the same 4 saves. Even better: a
`save_prof=1`-only baseline on 156 next to it, since the full GC alone varies 0.7-2.1 s between saves.

### 11c. A/B from main on Chromium 156: fast_ref + save_async v1 save 0.71 s

Both runs from main f7be667 (save_async v1 merged as ba7673d), main's hook and Lua DLL, Chromium 156 UI host with
software frames, back to back on the same 200 save. Same 4 saves, 140 s apart, the first 150 s after the loading
screen. A = `save_prof=1,native_prof=2`; B = A + `fast_ref=1,save_async=1` (the plain async mode, no verify).

| save | A total | A full GC | **A without GC** | B total | B full GC | **B without GC** | gain |
|---|---|---|---|---|---|---|---|
| 1 | 3,689 | 1,050 | 2,639 | 2,806 | 851 | 1,956 | -684 |
| 2 | 4,126 | 1,429 | 2,697 | 3,484 | 1,471 | 2,012 | -685 |
| 3 | 3,761 | 970 | 2,791 | 3,129 | 1,075 | 2,055 | -737 |
| 4 | 3,976 | 1,247 | 2,730 | 3,654 | 1,650 | 2,004 | -726 |
| mean | 3,888 | 1,174 | 2,714 | 3,268 | 1,262 | 2,007 | **-708 (-26 %)** |

(ms, server thread, save_prof steps.) Object counts match within 0.1 % (1.37-1.45 M per save in both runs).

- **Without the full GC, B is faster in all 4 saves, by 0.68-0.74 s.** The objects step per object: A 1.85-1.93 us,
  B 1.35-1.41 us. The full GC is not touched by either switch. It varies with the Lua heap at the time (A 970-1,429 ms,
  B 851-1,650 ms; collector state 1 = a GC cycle in progress gives the long ones), so the totals carry that noise:
  3.89 -> 3.27 s on average.
- Samples per 1000 objects (server thread), the same split as 11b:

| run | SaveObject without malloc | malloc in SaveObject | rest of the objects step (serialize, ByteSize, writes) | of it Clear |
|---|---|---|---|---|
| A | 0.775-0.812 | 0.034-0.041 | 0.336-0.374 + file writes 0.045-0.063 | 0.031-0.049 |
| B | 0.639-0.659 | 0.123-0.133 | 0.118-0.147, file writes on the worker | 0.004-0.010 |

  Same picture as 11 / 11b: fast_ref takes ~18 % off SaveObject, the worker takes ~0.3 per 1000 objects off the rest,
  and malloc in SaveObject is ~3.5x (+~0.13 s per save) while the worker runs.
- save_async per save: server thread 1,895-1,987 ms, waited 72-86 ms for queue space, then 0.4-0.5 ms for the worker;
  worker busy 952-1,012 ms; queue peak 256 messages / 6.26 MB serialized; 2,934-3,040 messages made, 2,700-2,776 big ones
  destroyed (v1); **private bytes +2.0-10.8 MB at peak**. File writes on the server thread: 272-289 (index + metadata only).
- 0 asserts in both runs, no REFUSED, no errors in the save lines. Play metrics in the 600 s window (one run each, so
  noise): tick 21.04 / 19.93 ms, server busy 50.7 / 50.3 ms per tick, frames <= 56 ms 92.1 / 92.5 %.
- B's game took 121 s to load (A 58 s). The extra time is a single 61 s gap in hook.log right after `init complete`,
  before the game's Lua starts. That looks like the known start-up stall (memory: Defender re-scanning the unpacked
  ACE folder during the engine's mod hash), not the switches. Neither switch runs before then.
- **Same bytes:** B runs `save_async=1` without a verify. The byte-identity evidence is the six verify saves of the
  same hand-over and worker serialize code: IDENTICAL twice in each of 130624 (v1), 162724 and 173400 (from main).
  v1's code in main is 5a6cf56's, the one that ran in 130624.

So on main and Chromium 156, fast_ref + save_async v1 take ~0.7 s off every save at 200 hearthlings (the part that
does not depend on the GC), for +2-11 MB while saving. Both are exact. `save_gc_lazy` (~0.3 s more, GC timing) stays
with the user.
