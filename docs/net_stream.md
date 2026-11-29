# Host -> client data: how the engine sends it, what it costs, exact cuts (research, 2026-11-22; no build)

Asked by the user via the coordinator: can the host -> client data be sent more efficiently? Research only. Sources:
- the decompile, read by a subagent and spot-checked. Evidence with RVAs and code quotes is in
  `docs\net_stream_re_notes.md`;
- the 200 save's 15-minute remote_probe run (`runs\20261122_002425`, steady state = minute 1 to minute 15, 16,465
  ticks);
- the 100 save's native profile (`runs\20261118_032204`).

[C] = seen in code or measured; [I] = inferred; [E] = estimate.

## 1. How the engine sends state
- **Single player does not use TCP.** The local client talks to the server through an in-process
  `SharedMemoryTransport`, endpoints 0/1 at 0xAFC810 [C]. `phase1_engine_architecture.md` said local TCP; that was
  wrong. Remote players use TCP or Steam.
- **Once per server iteration, for each client**, `Simulation::SendClientUpdates` 0x780A50 -> 0x7817C0 sends
  BeginUpdate, SetServerTick, `dm::Streamer::Flush` 0x519070, UpdateDebugShapes (always, usually empty), EndUpdate and
  queued call replies. Then `SendQueue::Flush` 0x69E900 hands the buffer to the transport [C]. The game tick runs after
  the send, so an update carries the previous iteration's changes. All of this runs on the simulation (server) thread
  [C].
- **Framing:** each frame is a 4-byte length followed by one protobuf `Update` (type field: 1 Begin, 2 ServerTick, 4
  UpdateObject, 5 Remove, 6 Alloc, 7 DebugShapes, 8 ObjectsInfo, 9 End) [C].
- **Compression:** zlib 1.2.8, `deflateInit2_(level 9, windowBits 15, memLevel 9)` (0x69D1A0, checked), `Z_SYNC_FLUSH`
  per buffer, one stream per connection [C]. It is used only when the transport is not local: never over shared
  memory, always over Steam, over TCP unless the peer is 127/8 or ::1 [C]. No setting controls it.
- **Change tracking:** every modify (a DataStore's `mark_changed`, 0xAB7290) puts the object into each streamer's
  changed set once, so **several changes of one object in one tick already go out as one message** [C].
  - Boxed objects (DataStore Lua data and 31 other types) are sent **whole**.
  - Maps and Sets send only their changed entries [C].
- **What a DataStore sends:** a protobuf `LuaObject` tree of the whole `_sv` table, encoded when dirty into a cache
  (+0x60), then deep-copied into the message (`DataObject::SaveValue` 0xE24630) [C].
  - Locally there is no comparison and no delta.
  - Remote clients get a VCDIFF delta against a per-client copy of the last bytes (`network.enable_data_object_deltas`,
    default on, 0xE24AA0). An unchanged table is still sent as a tiny delta, so it is never skipped [C].
- **Client:** the client main thread (also the render thread) inflates (remote only) and parses each frame. For every
  DataStore update it rebuilds the whole Lua table (0xE23850) and fires the client's traces (renderers, UI) [C].
- **Join:** `radiant:start_streaming` -> `Store::AddStreamer` 0x404E90 sends the whole store [C].
  - Every object goes to every client, with no interest filter.
  - `network.max_sequence_skew` (20) pauses a client's updates while 20 are unacknowledged [C].
- **Version check:** none on the wire [C]. The join reply carries `"version":"1.1.0.949"` and the host's mod list for
  the UI; whether the UI refuses a mismatch was not read.

## 2. Where the bytes and the time go
**Single player (200 save, steady 15 min, before appeal_noop_mark was on):** 45.5 DataStore encodes per tick, **0.75 ms
and 37.8 KB per tick** (uncompressed protobuf). That is 0.72 MB/s at 19 ticks/s, or 1.6 % of the 47 ms server tick
[C]. 63.5 % of encodes are the same size as that object's previous one, but equal size does not mean equal content.

| controller | encodes / tick | ms / tick | KB / tick | bytes / encode | same size | what it is |
|---|---|---|---|---|---|---|
| pathfinder | 9.81 | 0.176 | 8.4 | 860 | 6 % | the walking path (`set_current_path`, ACE follow_path 8.0 / stock 3.3 per tick) |
| appeal | 9.53 | 0.164 | 13.1 | 1,374 | 100 % | 61 % no-op marks, cut by `appeal_noop_mark` (on since the play test) |
| subject_matter | 0.20 | 0.090 | 4.3 | **21,347** | 64 % | conversation subjects; no UI or client reader (section 3) |
| happiness | 5.91 | 0.066 | 2.3 | 390 | 100 % | add_thought: new events with new start times (real changes) |
| attributes | 0.42 | 0.047 | 2.3 | 5,496 | 97 % | unknown share of no-ops |
| buffs | 0.66 | 0.042 | 2.5 | 3,857 | 28 % | |
| calendar | 1.00 | 0.033 | 0.6 | 608 | 100 % | the clock, a real change every tick |
| lease_holder / expendable_resources / ai / rest | ~16 | ~0.13 | ~4 | small | mixed | |

- **The whole client send** (0x780A50) is **2.29 % of the server thread** on the 100 save [C]:
  - streamer flush 2.01 %;
  - per-object state encode 1.72 %, of which the DataStore Lua encode is 1.29-1.38 %;
  - no zlib time (single player is not compressed).

  On the 200 save that is ~1.1 ms per tick in all [E].
- **Not measured yet:**
  - the native objects' share of the stream (mob positions, render info, sensors' Maps);
  - the real share of identical resends;
  - the client thread's receive cost (parse, table rebuild, traces);
  - everything that exists only with a remote client: VCDIFF, deflate and the per-client memory.
- **Multiplayer host, per remote client** [C structure, E size]:
  - every changed DataStore: `SerializeToString` of the whole value, VCDIFF dictionary hashing of the previous bytes,
    and a delta encode;
  - then zlib level 9 on the update;
  - all on the simulation thread, so it grows with the number of clients;
  - host memory: a copy of the last bytes of every streamed DataStore per remote client.

  Rough size at 37.8 KB/tick: 0.5-1.5 ms per tick per remote client on the 200 save, plus the item below.
- **Our own regression for multiplayer:** `dobj_cache_drop=2` (default on, also in `features.player.ini`) drops a
  DataStore's encode cache after **every** streaming save (hook `hk_dobj_save`, checked). With one local client that
  costs nothing. With K clients, each changed DataStore is encoded K times instead of once: about +0.75 ms per tick per
  extra client on the 200 save [E].

## 3. Exact cuts (host side only; plain clients keep working), ranked
1. **Fix `dobj_cache_drop` for multiplayer.**
   - Drop the cache once, after the last client's send of the iteration, not after each save.
   - Exact. Single player is unchanged; a multiplayer host saves ~0.75 ms per tick per extra client.
   - Small hook change: a list of DataObjects encoded this iteration, dropped at the end of 0x780A50. Check first that
     no Lua runs inside the send, so the objects are still alive.
2. **Do not stream `stonehearth:subject_matter`.**
   - Nothing reads it on the client: no stock or ACE UI, no client Lua (grep 2026-11-22).
   - Today: 0.09 ms and 4.3 KB per tick. It is the largest object per encode, 21 KB.
   - With `appeal_seen_items` on (17 % of samples add subjects), add an estimated ~0.6 ms and ~29 KB per tick on the 200
     save: **~0.7 ms and ~33 KB per tick** in all.
   - The client keeps the copy it got at join.
   - Proof still needed:
     - grep every loaded mod (workshop) for client or UI readers;
     - saving does not depend on the marks (save = mode 1, straight from the Lua table [C for the mode, I for the save
       path]);
     - no server-side `trace` on these datastores.
   - Build as a skip in the streamer, or no mark at all if no server trace exists.
3. **Skip identical DataStore resends** (appeal_noop_mark, made generic, per controller).
   - When the new encode equals the last sent one, send nothing. This saves the deep copy and serialization, VCDIFF and
     deflate per remote client, and the client's parse, rebuild and traces.
   - Exact only for controllers whose readers just redraw from the values, since a skipped update fires no client trace
     (the same proof as appeal, one controller at a time).
   - Size is unknown until the content-hash probe (section 5). The upper bound is the 63.5 % same-size share, but much
     of that is real changes of equal size (floats, timestamps). Expect 0.05-0.25 ms per tick on the host, more on
     clients [E].
4. **Paths only when someone draws them.**
   - The `stonehearth:pathfinder` path (9.8 encodes, 0.18 ms, 8.4 KB per tick, 22 % of DataStore bytes) is drawn only
     while "show hearthling paths" or "show NPC paths" is on (`pathfinder_renderer.lua:96`).
   - (a) Client side, exact with any host: while both options are off, the renderer skips its `clear()` +
     `create_buffers()` on every path update. This saves client and render work, 9.8 times per tick.
   - (b) Host side, skip the stream while no client shows paths: exact in single player (one settings file). In
     multiplayer the clients must tell the host, so it becomes a both-sides item (section 4).
5. **Swap instead of copy** (single player, together with `dobj_cache_drop`).
   - The encode cache is deep-copied into the message and then destroyed by our drop. On the last send of an iteration
     it could be moved into the message instead.
   - Exact. It saves the copy and the destructor. Size unknown until the probe; maybe 10-30 % of the 0.75 ms [E].

Not cuts:
- **Coalescing** is already there: one message per object per tick.
- **zlib level 9 -> 6 or 1 for remote clients** is host-only and plain clients inflate any level. But it trades bytes
  for host CPU, so it is a decision for the user after a measurement, not an exact cut.

## 4. Ideas that need Expanded on both sides
Any change to what is on the wire must be negotiated per connection, because the frames carry no version: a plain client
would misparse silently or crash. For example, the client offers its capabilities in a call before
`radiant:start_streaming`, and the host keeps the stock format for everyone else.
- **zstd or LZ4 instead of zlib-9:** much less host CPU per client for a similar size.
- **Field-level DataStore deltas:** send only the changed keys. The client rebuilds whole tables today, so this is the
  biggest client-side win, and a large build.
- **Client interest:** a client says it does not draw paths, or which entities its UI watches, and the host skips the
  rest for that client.
- **Rate-limited path updates:** a behaviour change (latency), not exact.
- **What breaks joining with plain players:** only wire-format changes. Section 3's cuts change which values are sent,
  not the format. Plain clients run the same stock or ACE UI, so the same "nothing reads it" proof covers them.

## 5. Measurements still needed
One ~20-minute slot on a copy of the 200 save, plus a probe-only hook build:
- (a) remote_probe v3: a content hash per DataStore encode (identical-bytes share per controller), and frame bytes per
  `Update` type (hook on `SendQueue::Push` 0x6A0D20), which gives the native objects' share of the stream;
- (b) client thread: time in the read queue 0x22BEC0, dispatch 0x22B8C0 and the table rebuild 0xE23850, per tick;
- (c) a 60-second capture of the raw frames, to test zlib levels 1 / 6 / 9 (and zstd) offline for remote-client
  estimates;
- (d) cross-check with the engine's own `network.dump_data_object_byte_counts=true` (a setting, no build).

A real multiplayer measurement (VCDIFF, deflate, per-client memory, the `dobj_cache_drop` regression) needs a remote
client. A second game instance joining over TCP on the same PC goes through the remote path: VCDIFF yes, compression no
(127/8 counts as local).

## 6. Built (2026-11-22; all exact, on by default, each with its own switch; not yet run in the game)
| cut | switch (off) | where | offline test |
|---|---|---|---|
| 1. `dobj_cache_drop` shares one encode between clients again | `dobj_drop_last=0` (features.ini) | hook `dobj_drop.h`; a hook on the per-client send 0x7817C0 marks the last streaming client (streamer +0xC0, session +0x60 == 1), and `hk_dobj_save` drops the cache only in that client's send (and outside any client send) | `native\test\build_dobj_drop_test.cmd`: 1 / 2 / 3 clients, joining clients, clients without a streamer, flow-control pauses, sends from outside the loop; every value received equals the current version; one encode per change when no client pauses; no cache held after an iteration without pauses; never more caches than stock. PASS 2,877,665 checks; 4 mutants of the real header fail |
| 2. no stream of `stonehearth:subject_matter` | `mods.stonehearth_expanded_aifix.subject_no_stream = false` | stonehearth_expanded_aifix: the five marking writers without their `mark_changed()` | `tools\luarun\tests\subject_no_stream_test.lua` on the real stock file, both Lua DLLs: `_sv`, results, side effects, random draws and errors equal to stock, 0 marks; PASS 100 x 2000; 4 mutations fail |
| 4a. no empty path redraw while path display is off | `mods.stonehearth_expanded_bugfix.path_redraw_skip = false` | stonehearth_expanded_bugfix client | `tools\luarun\tests\path_redraw_skip_test.lua` on the real stock renderer, plain `class()` and ACE's real unclasslib, both DLLs: node lines, uploaded content, buffers and errors equal; 17,642 redraws skipped; PASS 60 x 1500; 3 mutations fail |

Proofs used by cut 2, collected 2026-11-22:
- **No reader.** A read-only search of every archive of every installed mod: 65 Workshop items, the cy_* uploads (both
  folders), the dev copy's smods, Workshop ACE, our mods.
  - No UI file and no client Lua names subject_matter.
  - No UI wildcard trace expands an entity's components.
  - No server Lua traces the datastore.
  - Nothing patches the component, and nothing patches the path renderer (cut 4a).
- **Saving does not use the marks.** `dm::Store::Save` writes every object, and `DataObject::SaveValue` mode 1 encodes
  from the Lua table (`save_time.md`).
- **Destroyed datastores are already safe.** `DataStore::mark_changed` 0x1686460 is a no-op once the datastore is
  destroyed.

Cut 4b (the host skips the path stream while no client draws paths) is not built. In multiplayer it needs the clients
to tell the host, so it is a both-sides item.

## 7. Probe for cuts 3 and 5 and the zlib question: `net_probe=1` (dev, off by default, observe only)
`native\hook\net_probe.h`; it also switches `remote_probe` on. What it adds:
- **Identical resends:** `remote_probe.tsv` gets the columns `hashed` and `same_bytes` (per controller: encodes
  byte-identical to that object's previous one).
- **`net_probe.tsv`**, every minute:
  - frames and bytes per Update type (this gives the native objects' share);
  - client receive calls and time (handler 0x22BEC0, dispatch 0x22B8C0, table rebuild 0xE23850);
  - engine zlib 1.2.8 at levels 9 / 6 / 1 on the real stream, on a worker thread: bytes in / out and time per level,
    i.e. what one remote client would cost.
- **`net_frames.bin`:** a 60-second capture of the stream, starting 300 s after the first update.

Run asked for: ~20 min on a copy of the 200 save, `-Set "net_probe=1"`, from main with the commits above, hook built
by the coordinator. Optional cross-check: the engine's own per-controller byte counts, the user setting
`network.dump_data_object_byte_counts = true` (logged every second). Sizing follows from `same_bytes` (cut 3) and the
DataStore share of the frame bytes (cut 5).

## 8. Probe run netprobe_200 (2026-11-22 15:06, `runs\20261122_150645`; main with the cuts of section 6, 200 save, 1x, 15 min, `net_probe=1`)
Steady state: minutes 2 to 16, 16,533 ticks, 863 s. Run: 19.14 ticks/s, 46.91 ms/t (the probe's serialization is
included), 0 asserts, 0 script errors in the game log.

**First in-game check of the three cuts:**
- `dobj_drop_last`: 18,020 client sends, 0 "not last", 0 caches kept, 832,821 saves all dropped as before. Single
  player is unchanged, as designed.
- `subject_no_stream`: applied and running. `stonehearth:subject_matter` had 0 modifies for the whole run and only 19
  encodes in the 14 minutes (new objects); the rerun of section 5 had 0.20 per tick (~3,300 in that window).
- `path_redraw_skip`: applied and running ("first redraw skipped"), so the class patched is the one the renderers use.

**What the host sends (per server tick):**
- 265 frames, 59.9 KB uncompressed (1.14 MB/s at 19.1 ticks/s): 259 UpdateObject frames carry 59.6 KB; the rest is
  ~0.3 KB.
- DataStores: 40.1 encodes, 0.57 ms, 26.0 KB (the rerun of section 5 had 45.5 / 0.75 / 37.8: appeal_noop_mark and
  subject_no_stream at work).
- So ~219 frames and ~33 KB per tick are native objects (positions, sensors and the like), not Lua data.
- Joining resends the whole store: the first update after load was 142.8 MB.

**Identical resends (cut 3):** 26.9 % of DataStore encodes are byte-identical to that object's previous encode, i.e.
10.8 per tick and ~3.3 KB per tick.

| controller | encodes / t | identical | identical KB / t |
|---|---|---|---|
| happiness | 5.79 | **73.8 %** | 1.67 |
| appeal (after appeal_noop_mark) | 4.95 | 9.0 % | 0.61 |
| pathfinder | 9.38 | 5.9 % | 0.43 |
| build2:building | 0.21 | 94.3 % | 0.18 |
| attributes | 0.40 | 7.5 % | 0.17 |
| ai | 2.30 | 33.8 % | 0.11 |
| lease | 1.38 | 75.6 % | 0.07 |

**Client receive (client thread):**
- 5.0 ms per tick (9.6 % of a core): 265 dispatched messages at ~18 us each.
- Of that, the DataStore table rebuilds are only 0.35 ms (40 per tick).
- So the client's cost is mostly the native-object messages.

**zlib on the real stream** (engine zlib 1.2.8 on a worker, Z_SYNC_FLUSH per update, what one remote client costs;
the host runs it on the simulation thread):

| level | KB / t out | ratio | ms / t | us / KB in |
|---|---|---|---|---|
| **9 (engine)** | 12.72 | 0.2125 | **2.61** | 44.7 |
| 6 | 12.91 (+1.5 %) | 0.2157 | 0.86 | 14.6 |
| 1 | 15.17 (+19 %) | 0.2535 | 0.45 | 7.7 |

Level 9 costs the host 2.61 ms per tick **per remote client** (5.6 % of the 47 ms tick) and gives ~243 KB/s (~1.9
Mbit/s) per client. Remote clients also get VCDIFF deltas for DataStores, so their real bytes are lower.

### Sizing and ranking after the run
1. **zlib level 6 for remote clients:** -1.75 ms per tick per remote client on the host, for +1.5 % bytes.
   - Host-only: a plain client inflates any level, and the decompressed stream is identical.
   - Small change: the level argument of the SendQueue constructor's deflateInit2_ call (0x69D1A0: 9 -> 6).
   - Level 1 would save 0.4 ms more for +19 % bytes.
   - Multiplayer only; single player compresses nothing.
2. **Cut 3, generic identical-resend skip in the engine: not worth it.**
   - The engine must still encode to compare, so the host saves only the copy and the send for ~11 messages per tick
     (~0.04 ms).
   - Clients save ~0.3 ms per tick (11 x ~27 us).
   - Better are Lua no-op cuts like appeal_noop_mark where the share is high: **happiness (74 %, 4.3 identical encodes
     per tick)**, then lease and building. A happiness no-op mark would save ~0.05 ms per tick on the host and
     ~0.12 ms per tick on clients; the sites are add_thought :298 < :245 (3.9 per tick), :963 < :945, :872 < :781,
     :1019 < :926.
3. **Cut 5, move the cache instead of copying it: not separable with this probe.**
   - It would save the deep copy and our drop's destructor on every one of the 40 encodes per tick; estimate
     0.1-0.3 ms per tick.
   - It needs RE of the CopyFrom in 0xE24630 (protobuf arenas). Low priority.
4. **Next lead: the native objects** (~219 of 265 messages and ~33 KB per tick) decide most of the client's 5 ms per
   tick. The 60 s capture (`net_frames.bin`, 62.9 MB, 1,173 updates) can be decoded offline to see which objects they
   are.

## 9. After the run (2026-11-22, evening): happiness, zlib switch, native-object breakdown
### happiness_noop_mark: NOT built (not exact)
- The streamed happiness content is the `_sv` keys without a leading `_`. The capture shows `_thought_map`,
  `_thought_stacks` and `_last_*` never on the wire, and the 7 public fields 6,576 times each.
- Every public write in the stock component is followed by a mark inside the class, and no mod writes its `_sv` or
  traces it on the server (read-only search of every installed mod, 2026-11-22). So a no-op skip would be exact for
  the server and the stream.
- **But a reader uses the updates as a clock.** The citizen character sheet (stock `citizen_character_sheet.js:106-115`,
  ACE's override :127-138, the cm mod's copy) runs `_updateHappiness` on every happiness update. That recomputes each
  thought's "time left" label from the client calendar.
- The identical updates (74 %) are exactly the quick (8 min) and full (20 min) updates while current == target. Skipped,
  they would freeze those labels until the next real change. A visible difference, so the cut is dropped.
- Other readers: the citizens window only sorts on current_happiness; the delivery-quest dialog is not reached by
  nested updates; mood icons read the separate mood datastore. None of them would change.
- An exact variant would need the sheet to refresh its labels by itself (a UI behaviour change, a user decision) for
  ~0.05 ms/tick on the host. Not proposed.

### net_zlib_level (built, default 9 = stock)
Switch `net_zlib_level=1..9` (features.ini + features.player.ini, 9), hook `net_zlib.h`:
- The patch site is SendQueue's deflateInit2_ call (0x69D446-0x69D45A). The compiler derives windowBits (`lea
  r9d,[rdx+6]`) and method (`lea r8d,[rdx-1]`) from the level in edx, so the level cannot be patched alone. The patch
  rewrites the level byte and both displacements (same 13 bytes, windowBits stays 15, method 8).
- Checks before writing: the 13 stock bytes, the mov + call after them, and the call's thunk target 0x1129D80. No thread
  may be inside the sequence while it is written.
- Test `native\test\build_net_zlib_test.cmd` on the real DLL: one call in the constructor; the 6 other deflateInit2_
  callers are zlib / Poco and are untouched. Every level decodes to (L, 15, 8). PASS 73; 3 mutants fail.

### What the native objects are (`tools\net_frames_report.ps1` on the probe's 60 s capture, 1,173 updates)
Wire layout: `Update {1 type, 104 UpdateObject {1 Object {1 id, 2 timestamp, 3 value {<extension of the value type>},
4 dm object type}}}`. dm type ids come from each class's vfunc 12 (`mov eax, imm; ret`): 1 Set, 2 Map, 5 Boxed, 7
StringMap, 1001 Entity, 1004 DataStore, 1009 Mob, 1024 Boxed<Region3i>, 1026 Boxed<Region3f> ...
Per update (= per server tick), UpdateObject frames 55.9 KB:

| what | frames | KB | objects | identical | identical KB |
|---|---|---|---|---|---|
| DataStore Lua data (Boxed, LuaObject) | 37.1 | 23.1 | 6,064 | 27.3 % | 3.7 |
| transforms (Mob, entity movement) | 98.7 | 12.3 | 1,077 | 0.9 % | 0.1 |
| **Boxed<Region3i> (1024)** | **11.3** | **7.5** | **53** | **78 %** | **5.0** |
| StringMap entries | 1.1 | 4.5 | 116 | 17.7 % | 0.0 |
| Boxed<Region3f> (1026) | 5.5 | 2.8 | 974 | 22.5 % | 0.4 |
| Map entries (new entities' component maps) | 36.8 | 1.6 | 9,026 | 0 | 0 |
| Boxed strings (effect / animation paths) | 14.0 | 0.9 | 15,891 | 0.1 % | 0 |
| Boxed ints / bools | 28.9 | 0.9 | 20,272 | 15.4 % | 0.1 |
| new objects' records (effects 6.4, DataStores 2.6, entities 0.3 ...) | ~10 | ~1.1 | | | |

- **Lead: Boxed<Region3i> (type 1024).** 53 objects are resent every ~5 ticks with the same content: 5 KB per tick
  (9 % of the stream) and ~9 messages per tick for every client.
  - A Boxed<Region3i> is a field of a native component (Destination region / reserved / adjacent,
    RegionCollisionShape ...); some Lua sets it again and again with an equal region.
  - The same sets may also wake the server's destination traces: each change of a Destination region can restart the
    A* searches aimed at it (0xB477C0).
  - That makes this a lead for the A* work as much as for the network. To find the setters: a short probe of the
    Lua call sites that modify Boxed<Region3i> objects (as remote_probe does for DataStores).
- Transforms (positions) are real moves and the largest per-message count (99 per tick); the client's 5 ms/tick
  receive is mostly these ~260 small messages.

## 10. Proof for net_zlib_level 9 -> 6 (the user: "no for compression unless for sure no behavior changes")
`native\test\build_net_zlib_proof.cmd <net_frames.bin>` (`net_zlib_proof.cpp`).
- **Setup:** it maps the real stonehearthd.dll without running its init (`DONT_RESOLVE_DLL_REFERENCES`; zlib gets the
  test's allocator) and calls the **engine's own zlib 1.2.8**: deflateInit2_ 0x1129D80, deflate 0x1128D50,
  inflateInit2_ 0x112D800, inflate 0x112B660.
- **Input:** the probe's 60 s capture (1,173 updates, 304,713 frames, 62.9 MB).

**(1) The decoded stream is byte-identical at level 6 and level 9.**
- Host side, as SendQueue does: `deflateInit2_(L, 8, 15, 9, 0)` once, then `deflate(Z_SYNC_FLUSH)` per update.
- Client side, as RecvQueue does: `inflateInit2_(15)` once, then `inflate(Z_SYNC_FLUSH)` on the bytes as they arrive.
- Two deliveries: whole chunks, and random pieces of 1..4096 bytes with random output space.
- Result, at both levels and both deliveries: **1,173 / 1,173 updates inflate to the original bytes**. inflate only ever
  returned Z_OK / Z_BUF_ERROR (the only results the client accepts). PASS 33,050 checks.
- Negative control (`--corrupt`, one flipped compressed byte): exactly that update fails.
- VCDIFF runs on the client after inflate, on the parsed frames (DataObject load 0xE23850, delta against the previous
  bytes), so its input is the inflated bytes and is identical too. Level 6 is a different encoding of the same bytes.

**(2) The client does nothing else with the compressed bytes.**
- RecvQueue's read step 0x6A0A30 hands the received bytes to DecompressStream 0x69E3A0 = `inflate(Z_SYNC_FLUSH)`, and
  advances by zlib's total_in / total_out.
- The checks on that path are:
  - inflate's result (Z_OK, or Z_BUF_ERROR = wait for more);
  - `readBuf_.size() <= ReadBufferSize` (16 MB) on the decompressed buffer, which is identical at any level.
- Flow control (`network.max_sequence_skew`) counts updates (BeginUpdate / FinishedUpdate), not bytes.
- No hash, size limit or sequence number is taken over compressed data.
- The zlib header differs only in its FLEVEL hint (78 DA at level 9, 78 9C at level 6). inflate ignores the hint, and
  both FCHECKs are valid.
- The sender's output area (0x1001406 for a 16 MB buffer) is the worst case for any level (stored blocks), so no new
  overflow case.

**(3) Only the host's simulation thread changes.**
- deflate runs in SendQueue::Flush on the simulation thread, once per remote client and update: 2.56 ms per update at
  level 9 against 0.78 ms at level 6 on this capture (offline, the engine's code). The probe run measured 2.61 /
  0.86 ms per tick.
- The wire gets +1.5 % bytes (14.31 vs 14.10 MB).
- The client's inflate is unchanged: 0.09 ms per update at both levels.
- Nothing in the game logic reads compression results. The effect is shorter host frames (more ticks per second when
  the host is server-bound) and slightly more upload.

**Verdict: no behaviour change beyond timing and +1.5 % bytes.** The switch stays at 9 (stock) until the user decides.

## 11. The player's toggle: "Multiplayer compression: Enhanced / Standard" (user decision 2026-11-22)
The user: "do a toggle for multiplayer compression. Call it Enhanced or something if it really is only net positive".
**The default is Standard since 2026-11-26** (user decision after the beta 2 play test, `beta2_feedback.md` S2; it was
Enhanced until then). A player who saved a choice keeps it; nothing saved now means Standard.
- Settings, System tab, the "Stonehearth Expanded" block (after the Discord status; "Memory use" was removed the same
  day): Enhanced = level 6; Standard = level 9, the base game and the default. The hint under the row: about 3x less
  processor time per joined player when hosting, about 1.5 % more network data, players joining need nothing.
- Saved on OK as `user_settings.json` `mods.stonehearth.stonehearth_expanded_net_compression` = 6 / 9. Nothing saved, or any other
  value, counts as Standard (the default): on the page (`def`, `savedAs`) and in the hook (`netz::parse_choice` gives
  -1, `netz::decide` then `kDefault`).
- Read once at start, so a change applies after a restart. The page asks
  `/stonehearth/ui/stonehearth_expanded_hook/netcomp` (`brand.h`, reply `z<level>`) what this session runs and shows "Takes
  effect after restarting the game" while the choice differs.
- `features.ini` `net_zlib_level` (both ini files): -1 = the player's choice (the default); 1..9 = forced for tests.
  It stays -1 with the Standard default: 9 there would also lock out the player's Enhanced. Benchmark runs
  (`SHEXP_NO_USER_SETTINGS=1`) do not read the Settings and run the default, Standard (Enhanced until 2026-11-26;
  single player compresses nothing, so benchmarks do not change). The hook logs
  `net_zlib_level: multiplayer compression level <L> (<why>)`, with ": stock, no patch" at 9.
- Tests:
  - `native\test\build_net_zlib_test.cmd`: the patch site, plus the choice logic (forced range, `parse_choice`,
    `decide`'s order features.ini > benchmark run > saved > default Standard, exact reasons, the endpoint reply).
    8 mutants fail; the 8th makes the default Enhanced again.
  - `tools\settings_harness` (System tab): the row, its hint and tooltips, start as saved (nothing saved: Standard),
    the restart note, what OK saves, the forced-level and saved-but-not-running cases (`?net=6|9|x`, `?netrun=N`).
  - In game, `tools\netcomp_game_test.ps1` (4 launches of the dev copy; beta readiness A2; since 2026-11-26 it expects
    the Standard default: A nothing saved -> 9 and picks Enhanced, B Enhanced saved -> 6, C benchmark -> 9, D forced 6).
    The run below is from the Enhanced default: **ALL PASS, 28 checks**, 2026-11-22 21:12, main 56a62ad,
    `runs\netcomp_game_test_20261122_211241` (summary + screenshots).
    - Nothing saved: the hook runs 6 and patches the SendQueue. Settings > System shows the row with Enhanced, the
      hint and no note.
    - Picking Standard shows the note. OK shows "Restart required ... Multiplayer compression: Standard" and saves 9.
      Reopened, the page still has the note while the hook replies z6.
    - After the restart the hook runs 9, "stock, no patch". The page shows Standard with no note. Enhanced + OK saves 6.
    - Benchmark mode with Standard saved: 6. Benchmark mode + `net_zlib_level=9`: 9 (features.ini).
    - After ui-i18n, the Graphics and System tabs' Stonehearth Expanded blocks show English texts: 43 texts,
      9 tooltips, no raw keys, empty labels or unfilled placeholders.
    - The UI host's log has no JavaScript errors from our scripts. Two come from other mods in the dev copy
      (autoharvest_mod, hunter).
    - user_settings.json was restored byte for byte, and the save copy was removed.

## 12. Region probe run regionprobe_200 (2026-11-22 19:48, `runs\20261122_194839`; main 8fea4a4, 200 save, 1x, 15 min, `region_probe=1`)
The lead of section 9: who sets Boxed<Region3i> objects again with an equal region, and do those sets restart A*?
- 146,635 Lua `modify` calls on Boxed<Region3i> in 934 s (15,698 game ticks): 9.3 per tick, 80.5 % equal (7.5 per tick).
  That matches section 9's stream (53 objects every ~5 ticks, 78 % identical) from the earlier run on the same save.
- **A\*: nothing.** OnDstChanged ran 1,862,776 times, none inside a Lua region modify, and no restart was requested
  inside one. None of these regions is a destination region, so the A* angle of the lead is closed.
- Sites (innermost two Lua frames; all base game `stonehearth\services\server\mining\mining_service.lua`):

  | site | calls | equal | what |
  |---|---|---|---|
  | `:778 mine_point < ace_mining_zone_component.lua:356` | 107,293 | **98.7 %** | `_mined_region:optimize_changed_tiles` |
  | `:836 _update_interior_region < :780` | 12,776 | 78.4 % | `_interior_tiles:optimize_changed_tiles` |
  | `:835 _update_interior_region < :780` | 12,776 | 16.4 % | `_interior_tiles:add_cube` |
  | `terrain.lua:508 < :775` | 6,895 | 0 | `radiant.terrain.subtract_point` |
  | `:777 mine_point < ace_mining_zone_component.lua:356` | 6,895 | 0 | `_mined_region:add_point` |

- **The cause: `mine_point` never clears the mined region's changed set.** Line 778 optimizes every tile changed since
  the game was loaded. Then nothing calls `clear_changed_set()`, unlike line 837 for the interior tiles and the client's
  x-ray tiles. Each mined block therefore re-optimizes, and re-sends to every client, all the mined-region tiles touched
  so far, and they come out unchanged.
  - Modifies per mined block, by minute: 5.5 (minute 2), 9 (minutes 3-6), 12.6, 18.2, about 20 (minutes 9-11), 21-23,
    24.7 (minute 15). The number grows with the tiles mined since load, for as long as the session lasts.
  - The site is 90 % of all equal modifies (105,911 of 118,018). That is about 4.5 KB per tick of the stream's
    55.9 KB/t (section 9 table), sent to every client, plus the client's work to apply it.
  - Server processor time for the re-optimizes is small: 6.8 per tick, on regions of about 490 bytes each.
  - Nothing else in Lua reads that changed set. The base game, ACE 0.9.6.21b and our mods only have line 778 and ACE's
    `insta_mine` (`ace_mining_service.lua:301`, the same pattern). The water component and `_recalculate_interior_region`
    only read the content.
- **Interior tiles (836) are cleared.** Their 78 % equal sets are optimizes that find nothing to merge, and add_cubes of
  columns already in (835: 16.4 %). Avoiding those means skipping the notify on an equal set, which would also skip the
  Lua traces. That is not exact, so it is not pursued.
- **Fix candidate, not built:** `self._mined_region:clear_changed_set()` after line 778, in the stonehearth.smod
  patches. ACE's `insta_mine` would need the same line in `stonehearth_expanded_ace`. Open before it can be called
  exact:
  1. Confirm in the engine that only Lua reaches the changed set of the mined region's tiled-region wrapper.
  2. Show that `optimize` is idempotent on an already optimized tile. Then the cube layout, the saves and the stream
     content stay exactly stock and only the resends go. If it is not idempotent, the point set is still the same, but
     the cube layout and the `each_point` order could differ.
  3. Measure the gain, network and client, with a mining-heavy multiplayer session.
- Run: 18.14 ticks/s, 0 asserts, 0 script errors; `region_probe.tsv` + one `region_probe_m0NN.tsv` per minute.
