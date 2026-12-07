# Send path: the DataStore encode, the streaming save, send_async (1.1 item 22)

Branches `send-path`, `send-path-2` (piece 1c). Engine: stonehearthd.dll 1.1.0.949 (RVAs). Code: `hook/src/lua_encode.h`, wired in
`stonehearth_expanded.cpp` (features, `hk_dobj_save`, summary, minute log), `hook/src/gap_probe.h` (one new row).
Offline test: `hook/test/build_lua_encode_test.cmd` (`lua_encode_test.cpp`, 29 mutants in `lua_encode_mutants.ps1`).

## Where the time goes (405 save, 4x, gap probe run 20261204_151903)

Per ticked frame (71.8 ms/t): the local client send 0x780A50 5.92 ms/t = Streamer::Flush 0x519070 5.88, of which the
Lua-data encode 0x7C85E0 4.37 ms/t (181 calls per tick, 24 us each); SendQueue::Flush 0x69E900 0.01 ms/t. The send runs
after LoopIteration, so at 4x every ms of it lengthens the frame.

The encode chain (names from the decompile round 6, source lib\marshall\convert.cpp): lua::DataObject::SaveValue 0xE24630
-> lua_to_protobuf_value 0x7C85E0 (a visited table, the LuaObject extension 206 of the
output Value) -> LuaToProtobuf 0x7BE680 (per value) -> lua_table_to_protobuf 0x7C5E50 (per table). Every Lua value is held in luabind
objects (registry refs), so a table entry costs ~6 luaL_ref / luaL_unref and ~15 Lua API calls; that is most of the
24 us, not the protobuf work.

## Piece 1: `lua_encode_fast` (exact native encoder)

The hook on 0x7C85E0 walks the value with the plain Lua API on the value's own stack and builds the same LuaObject tree
with the engine's own protobuf code (constructors, RepeatedPtrFieldBase::Reserve, the string setter, mutable_userdata,
the extension lookup) and the same inline field stores (checked byte for byte at install). Same order everywhere:
tables numbered in visit order, entries in lua_next order, key before value, remote mode's `_` key skip (not
`__classname`, strcmp), userdata keys skipped, `__fields` iterated in remote mode.

Where stock can run Lua code or does anything unusual, the engine's own code does that value, at the same point:
- userdata values: UserdataToProtobuf 0x7C8980 with a luabind object from luabind's own handle ctor 0x1E3060 (as stock);
- delegated to stock's LuaToProtobuf 0x7BE680 (with a real Lua visited table holding every table numbered so far, and "n"):
  a table with a metatable (its `__type` / `__saved_variables` / `__fields` lookups can call `__index`), a raw
  `__type` or `__saved_variables`, a truthy non-table `__fields` in remote mode, light userdata and threads (stock
  throws), a stack that cannot grow.
A plain table has no metamethods, so stock's gettable lookups on it are raw lookups without side effects. Until a
delegation needs the Lua visited table, visited tables are kept in a pointer map, each anchored by one registry ref
(so a table Lua code drops during a userdata conversion cannot be collected and its address reused while numbered).
Differences from stock: fewer registry refs and Lua allocations (GC timing only). Exceptions pass through; the stack
top, the anchors and the visited object are released on the way out.

Covers both callers: streaming (marshaller flags 2) and saves (flags 0, SaveObject: save_time.md, ~85 % of a save).

`lua_encode_fast=2` (verify): stock fills the output (used), ours fills a scratch Value; both LuaObject trees are
serialized (0x6EA560 ByteSizeLong, 0x6F0630 InternalSerializeWithCachedSizesToArray) and compared byte for byte
(summary `lua_encode_verify_*`, the first 8 mismatches logged with both byte strings). Both are timed, the order
alternates. Lua code stock runs (metamethods, userdata conversion) runs twice in this mode.

Offline (the engine's own encoder on the real image, both Lua DLLs): byte-identical on 45 hand cases x 3 (remote,
store, from a coroutine), 400 fuzz values x 2, exceptions through our frames, verify mode; **2.9-3.5x faster per
encode** (small _sv-like table 6.8 -> 2.0 us, medium 50 -> 16 us, large 1250 -> 405 us).

## Piece 1b: `dobj_encode_direct` (the streaming save without the cache)

SaveValue mode 2 with dirty set: stock clears its cache Value (this+0x60, Value::Clear 0x6EC2E0), encodes into it,
clears dirty, then copies it into the message (mutable_object 0x6FDB10, CopyFrom 0x6EDEA0). `dobj_cache_drop=2`
(default) destroys that cache right after. When the drop follows anyway, `dobj_encode_direct=1` makes the same host
check (0xC60CC0) and marshaller, then Value::Clear on the message's object and the encode straight into it. Gone: the
cache's allocations, the CopyFrom and the drop's frees; and the streamer reuses one Update per object
(net_stream_re_notes.md 3.3), so the encode writes into that message's cleared tree instead of allocating.
Same bytes: CopyFrom = Clear + MergeFrom, MergeFrom copies the set fields and the repeated elements in order, and an
encode into a cleared tree sets exactly what an encode into an empty one does (proto2 Clear resets every has-bit; the
kept elements are written over, never read). Only when: mode 2, dirty, the drop applies (dobj_drop_last: the last
streaming client), the message has no object yet, remote_probe off. Stock's SaveValue code (host check + mode-2
path, 147 bytes) is checked byte for byte at install. If the encode throws, the message's object is cleared and its
has-bit taken back (stock throws before touching the message).

`dobj_encode_direct=2` (verify): stock's path is used; the direct encode runs into a scratch Value reused the same way;
the bytes are compared (summary `dobj_direct_verify_*`).

Offline, against the engine's own SaveValue 0xE24630 (a DataObject and two reused messages made in the test, the host
check a stand-in): byte-identical over 200 saves in a row (hand cases both ways round, the timing tables, 100 fuzz
values), with stock's encoder and with ours. Per streaming save: small 7.1 -> 2.4 us (lua_encode_fast) -> **0.66 us**
(both), medium 51 -> 17.8 -> **5.4 us**, large 1320 -> 515 -> **150 us**: **~9-11x with both**, 3.3-3.6x on top of
lua_encode_fast alone.

Expected in game (estimate, to be measured): send_lua_encode 4.37 ms/t -> ~1.5 with lua_encode_fast; with
dobj_encode_direct also the CopyFrom / drop and most allocations go: the streamer flush 5.88 ms/t -> ~1.5-2.5 ms/t,
i.e. ~3.5-4.5 ms off a 71.8 ms frame at 405 / 4x.

In game (verify run 20261204_173716, 405 save, 4x, 15 min): lua_encode 4,685,707 verified / 0 mismatches, dobj_direct
2,237,628 / 0 / 0 exceptions, 0 script errors. Per call stock 17.89 us vs ours 11.57 us (encode, 1.55x, not 3x), 29.04 vs
20.69 us per streaming save. `lua_encode_delegated_metatable` 4,006,368 of 33.6 M tables (12 %): piece 1c.

## Piece 1c: `lua_encode_meta` (tables with a metatable)

Which tables (from the Lua code: radiant, stonehearth, ACE 0.9.6.22c; the new summary rows split them in game):
- Controller references inside an _sv (`self._sv.x = radiant.create_controller(...)`: 43 direct sites in stonehearth, 10
  in ACE, plus controllers kept in lists / maps of an _sv). The instance is an unclasslib object (raw
  `__type = "object"`, its class as metatable with `__index` = the class, the class's metatable class_mt with
  `__index` = class_mt) or a radiant.class object (class `__index` = the class; the class's metatable has no `__index`),
  with a raw `__saved_variables` = its DataStore. Stock encodes the DataStore userdata.
- radiant.class data objects without `__saved_variables` (e.g. a building blueprint's `_sv.data`, the wall / room /
  roof data classes made with `radiant.class(BuildingData, ...)`): stock encodes them as tables. These carry nested
  plain tables, all of which stock's slower code then converted too.
- Rare, staying delegated: a function `__index` (game master NodeContext, unclasslib classes with `__get`); the
  `__fields` / `__nils` sv tables exist only with `mods.radiant.use_sv_tables` (default false).
A delegation also makes the encode build its Lua visited table (from the pointer map), and every later table of that
encode is then numbered through it: one controller reference slows the rest of its _sv.

`lua_encode_meta=1` (with lua_encode_fast) resolves such a table itself when stock's lookups on it run no code. Stock's
lookups are luabind index proxies = lua_gettable (`__type`; `__saved_variables` for "object" and in
saved_variables_or_self 0x7BE4B0; remote mode's `__fields`, twice when truthy). Lua 5.1's luaV_gettable on a table:
the raw value; if nil, the metatable's `__index` (fasttm = a raw get of "__index"; the flags byte only caches its
absence): none -> nil, a function -> called, a table -> indexed the same way, anything else -> its type's metatable
(up to 100 times, then an error). `chain_get` walks exactly that for up to 32 tables and gives up on a function or a
non-table `__index` (or a longer walk); luabind::type, toboolean, object_cast<const char*> on a string and the
lua_next iteration run no metamethods. So when the walk finds the value, stock's lookup returns that value and runs
nothing, in any order and any number of times. When it cannot, the whole value goes to stock's convert before anything
was numbered or written; stock repeats the same side-effect-free lookups and calls the function where it would anyway.
Then stock's steps: `__type` the string "object" (stock compares 7 bytes with "object\0", i.e. strcmp) with a nil
`__saved_variables` -> stock's error path (delegated: type nil, an error log line); follow `__saved_variables` while
truthy and the value is a table (a longer chain than 64 is delegated: stock would loop on a cycle); the end value as
stock's switch: a table is numbered and iterated (remote: its `__fields` looked up the same way), a userdata converted
by the engine's own 0x7C8980, other values as before; light userdata / threads delegated (stock throws). Plain tables
with a raw `__type` / `__saved_variables` take the same path (they were delegated as raw_type / raw_saved_variables).

Offline (both Lua DLLs; 3184 cases, 14388 checks, 0 failures each): every hand case (76, with 31 new class-likes:
controller references, radiant.class data, `__index` chains, `__saved_variables` from the class / to strings, numbers,
functions, tables, a false one shadowing the class's, "object" with and without `__saved_variables`, "object\0x",
`__fields` from the class, a function `__index` deeper in the chain, a string `__index`, a 41-table chain, class-likes as
keys and shared) and the 400 fuzz values (now with class-like metatables and `__saved_variables` chains) with the switch
off and on, both marshaller modes and from a coroutine; exceptions thrown inside resolved values; verify mode; the save
model and the engine's SaveValue. Timing, an _sv-like table with 12 controller references and 6 data objects: stock
81 us, lua_encode_fast 67-74 us (1.1-1.2x: the delegations), + lua_encode_meta 26.5-28.6 us (2.8-3.1x). Plain tables
unchanged (SMALL / MEDIUM / LARGE within the run-to-run noise). 11 new mutants (19-29: raw-only lookups, a function
`__index` taken as none, "object" errors encoded, one `__saved_variables` step only, `__fields` read raw or not
iterated, false followed, a raw false taken as a miss, the switch not switching): all caught, as the 18 before.

Expected in game (estimate): 11.57 us ours / 17.89 us stock per call in 20261204_173716 means about 47 % of stock's
encode time sits in the delegated values (and their subtrees, and the Lua visited table they force); resolved at
~3x, ours should come to ~6.5-7.5 us per call: ~0.8-0.9 ms/t less at 405 / 4x (181 encodes per tick).

Summary rows: `lua_encode_meta`, `lua_encode_resolved_metatable` / `_raw_keys` (resolved here), `_to_userdata`
(controller references), `_to_table`, `_to_other`, `_self`, `_index_hops`; new delegation rows
`lua_encode_delegated_function_index`, `_other_index`, `_object_without_saved_variables`, `_saved_variables_chain`.

## Piece 2: send_async - not built

After the encode (which reads Lua, so stays on the game thread), what is left of the send:
- SendQueue::Flush: 0.01 ms/t (the local transport is a memcpy into the shared-memory ring; single player has no
  compression).
- SendQueue::Push 0x6A0D20 (from Streamer::PushUpdate 0x51DBB0): ByteSizeLong + serialization of each Update into the queue's 16 MB buffer, right when the
  streamer pushes it. That is the only movable work.
Why not: the streamer reuses ONE Update message (SendChangedObjects 0x51CEE0 clears it per object) and refills it as soon as Push returns.
A worker would need its own copy: a Swap hands it the tree but leaves the streamer an empty message, so every object
allocates its tree again on the game thread (the cost dobj_encode_direct removes); a CopyFrom costs about what the
serialization saves. Keeping order also means the next flush waits for the worker. New gap row
`gap_send_queue_push_ms_per_tick` (hook.log "send queue push") measures Push in game; build send_async only if it is
>= ~1 ms/t after pieces 1 and 1b (item 22's rule).

## In-game checks (the user runs them)

1. Verify run: `lua_encode_fast=2`, `dobj_encode_direct=2`, `gap_probe=1` (phases=1 is the default), 405 save
   (1794999000400), 4x, 10-15 min, plus one manual save near the end (the save path). Pass: `lua_encode_verify_mismatches`
   0, `lua_encode_other_threads_mismatches` 0, `dobj_direct_verify_mismatches` 0, no "VERIFY MISMATCH" in hook.log, 0 script
   errors, both "ON" lines in hook.log, `lua_encode_verified` and `dobj_direct_verified` > 0, `dobj_direct_exceptions` 0.
   Read: `lua_encode_verify_stock_us_per_call` vs `_ours_`, `dobj_direct_verify_stock_us_per_save` vs `_direct_`,
   `lua_encode_delegated_*`, `dobj_direct_fallback_*`, `gap_send_queue_push_ms_per_tick`.
2. Then one "on" run (`lua_encode_fast=1`, `dobj_encode_direct=1`, `gap_probe=1`) against 20261204_151903:
   `gap_send_lua_encode_ms_per_tick`, `gap_send_streamer_flush_ms_per_tick`, `gap_frame_ms_per_tick`, ticks/s.
3. Piece 1c verify run: as 1 plus `lua_encode_meta=1`. Pass: as 1, and `lua_encode_delegated_metatable`,
   `_raw_type`, `_raw_saved_variables` 0, `lua_encode_resolved_metatable` > 0, the "ON ...; lua_encode_meta" line in
   hook.log. Read: `lua_encode_resolved_*` (which tables), the remaining `lua_encode_delegated_*`, and the per-call
   stock / ours times against run 20261204_173716 (11.57 us ours there).
