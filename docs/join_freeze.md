# Multiplayer join freeze: where the host's seconds go (analysis, 2026-12-05; fix A built, off by default: section 7)

User report (Beta 4, Steam multiplayer): the host froze when player 2 joined; the engine logged "took 2213 ms to flush
streamer" at the join. Sources: the user's log (join at 22:08:56), the engine (RVAs below), an offline benchmark on the
same save the host had loaded (`1794725303089`, "Serene Cyberguard"). [C] = code or log, [M] = measured offline,
[E] = estimate.

## 1. What happens at a join
1. `radiant:start_streaming` (0x766ED0) makes the client's Streamer; `Store::AddStreamer` 0x404E90 marks every object
   of the store (1.1 M on this save) for it. Not timed, not logged [C].
2. Next server iteration, `SendUpdatesToClient` 0x7817C0 for the new client:
   - `Streamer::Flush` 0x519070 encodes every object (DataStore Lua data + VCDIFF against an empty dictionary for a
     remote client, natives, protobuf) into 16 MB SendQueue buffers. **This is the only part the engine times** ("ms to
     flush streamer", warns over 100 ms) [C].
   - then `SendQueue::Flush` 0x69E900: for a non-local transport each buffer is deflated at level 9 (`DeflateBuffer`
     0x69E210, one `deflate(Z_SYNC_FLUSH)` per buffer) and handed to the transport. Steam: `SteamTransport::Send`
     0xAFAC00 cuts it into `steam.max_packet_size` packets (default 523 bytes) [C].
   - all of it on the simulation thread [C].
3. The client acks the update only after it has loaded it; the host goes on ticking meanwhile (sequence skew pause for
   that client only) [C].

## 2. The user's join, from the log
| time | event |
|---|---|
| 22:08:56.49 | `Player 'steam_1' joined`, the client's SendQueue made; then ~17 s of client-side loading, host ticking normally |
| 22:09:13.98 | (computed) the encode starts |
| 22:09:14.53 - 16.10 | buffers 2..7 allocated, one every ~0.31 s: the join update is ~6.3 x 16 MB = **~100 MB** before zlib |
| 22:09:16.19 | `took 2213 ms to flush streamer` |
| 22:09:19.04 | `started buffering client updates (seq:19183 ack:0)`: the first check of the next iteration |
| 22:09:35.88 | the client acks the join update (its own ~17 s load) |

- After the logged 2.2 s, **another ~2.4-2.85 s** passed before the next iteration: the level-9 deflate of ~100 MB,
  ~48,000 Steam sends of 523 bytes, one tick. The sequence numbers agree: 335 updates between the join update and
  22:09:35.93 at the host's ~19.8 per second put the next iteration at ~18.6-19.2 s [C + E].
- The steam send never waited (no "Sleeping while send queue is full" at the join). Those lines at 22:05:04-06 and
  22:05:53-55 are the host's own client at the two save loads (shared-memory ring), not the join [C].
- **So the simulation was stopped ~5 s (plus the unlogged AddStreamer), not 2.2 s**: no ticks and no updates to anyone,
  the host's own view included.

## 3. zlib on the join payload (offline, `hook\test\join_zlib_bench.cpp`, the engine's own zlib 1.2.8) [M]
Payload: the save `1794725303089` framed as the join frames it (141.7 MB, 9 buffers; save form, so DataStores are whole
trees, not VCDIFF). Ryzen 7 9800X3D, below-normal priority, best of 2:

| level | ms | vs 9 | out MB | bytes vs 9 |
|---|---|---|---|---|
| 9 (stock) | 5,265 | | 24.20 | |
| 7 | 2,577 | -51 % | 24.36 | +0.6 % |
| 6 | 2,004 | **-62 %** | 24.54 | **+1.4 %** |
| 5 | 1,413 | -73 % | 25.59 | +5.8 % |
| 4 | 1,137 | -78 % | 26.83 | +10.9 % |
| 1 | 742 | -86 % | 30.32 | +25.3 % |

- By half: DataStore data L9 30.9 ms/MB (L6 -64 %, L4 -79 %, L1 -86 %); the rest L9 50.8 ms/MB (-67 / -83 / -89 %).
  The steady remote stream (net_stream.md section 8) has the same shape (L6 -70 %, L1 -83 %).
- The save form deflates slower than the real stream form (5.3 s offline for 141.7 MB vs <= 2.85 s for everything after
  the encode in the log for ~100 MB), so take the **percentages**, not the absolute ms: at the user's join the deflate
  was ~2.3-2.7 s [E].
- **Join-only level is exact for the receiver:** one stream at 9 (200 steady updates of the net_probe capture), the
  engine's own `deflateParams` (0x112A0F0, present but unused in the engine) to L for the 9 burst buffers, back to 9 for
  973 more steady updates: every buffer and update inflates byte-identical at L = 6, 4, 1. With L = 4..8 (same deflate
  function as 9) the compressed steady stream after the burst is even **the same bytes as stock's**; with L = 1 it
  differs (same inflated bytes). PASS 9,849 checks.

## 4. Fixes
| fix | effect at the user's join | exact? | size / risk |
|---|---|---|---|
| **A. join_zlib_level**: buffers >= 4 MB (bursts only; steady updates are ~60 KB) deflated at 6 via the engine's deflateParams, back to the session level after | **-1.5 to -1.9 s** of ~5 s; +1.4 % bytes for the burst (+0.3 MB) | same game state, same inflated bytes; only the burst's compressed bytes differ (proved offline) | small (one hook on DeflateBuffer 0x69E210 + byte checks of 0x112A0F0) / low |
| A at level 4 / 1 | -1.8..2.2 s / -2.0..2.4 s; +2.6 MB / +6 MB for the joiner to download | same as A (level 1: later steady bytes differ too) | same |
| B. already on main since 12-04: lua_encode_fast + dobj_encode_direct | part of the 2.2 s encode; in game 29.0 -> 20.7 us per streaming save, so maybe -0.3..0.5 s [E] | exact (verified 12-04) | none (verify at the join) |
| C. deflate + send of a burst on a worker thread (Steam only) | -2.4..2.85 s (all of it), level-9 bytes | exact bytes | medium-large / medium (threading in SendQueue, buffer recycling, transport lifetime; TCP not thread-safe) |
| D. bigger `steam.max_packet_size` on the host | unknown: the ~48,000 SendP2PPacket calls are not measured | same byte stream, other packet cuts (the reader takes any packet size) | config / unknown: measure first |
| E. spread the join resend over several ticks | the freeze becomes a slow-down | **not exact**: the client applies a half-sent world | large / high |
| F. send without waiting | nothing: Steam never made the host wait at this join | - | - |

Not touched: the remote-only VCDIFF of every DataStore (the join's encode is ~0.6 s slower than the local load's of
the same world); skipping it changes what is on the wire and the later deltas.

## 5. In-game check
- Needs a client whose transport compresses: Steam (a second account on another PC) or TCP from a non-loopback
  address. A second instance on this PC over 127.0.0.1 does NOT compress (127/8 counts as local); over the PC's LAN IP
  it does (ASIOTransport only treats 127/8 and ::1 as local). Whether two instances on one Steam account can both run
  and authenticate is untested.
- The fix should log each burst: buffers, MB in / out, deflate ms and level, and the SendQueue flush total (so the
  Steam send's share shows). Compare with the user's log: 2213 ms + ~2.85 s gap to "started buffering".
- Joiner: loads normally, no inflate errors, no disconnect, 0 script errors.

## 6. Verdict
- **A (join_zlib_level, level 6): worth it.** Small, exact for the receiver, about a third of the stall.
- B: already done; check its share at the join.
- C: not worth it now (the remaining ~0.8 s after A does not pay for the threading risk).
- D: measure first. E, F: not worth it.
- Release plan: no item covers this yet (items 5, 8, 30 are other multiplayer issues).

## 7. Fix A built: `join_zlib_level` (2026-12-05, off by default until the user decides)
- features.ini + packaging\features.player.ini `join_zlib_level=0` (0 = off, nothing hooked). 1..9: a send buffer of
  4 MB or more is deflated at that level. Code: `hook\src\join_zlib.h` (logic + engine facts) and the join_zlib section
  of `stonehearth_expanded.cpp` (two prologue hooks, installed only when on).
- Hook points [C]: `SendQueue::DeflateBuffer` 0x69E210 (stolen 8 bytes: `mov rax,rsp / push rdi / sub rsp,60h`) and
  `SendQueue::Flush` 0x69E900 (stolen 5: `mov [rsp+8],rcx`). Before hooking, the hook compares DeflateBuffer's first
  0x55 bytes (through its `deflate(strm, Z_SYNC_FLUSH)` call), the call's thunk 0x5A9A7 -> deflate 0x1128D50 and
  deflate's first 16 bytes, Flush's first 16 bytes and its call 0x69EE13 -> thunk 0xB0FF -> DeflateBuffer, and all 298
  bytes of zlib's `deflateParams` 0x112A0F0 (nothing in the engine calls it; the long pieces as FNV-1a 64 hashes: only
  16-byte prologues of engine code sit in the repo, as for every hook). Any difference: REFUSED, nothing hooked.
- Per buffer: read the stream's level / strategy from its state (only if `state->strm` points back at the stream, level
  1..9, strategy 0..4, nothing left in avail_in); if the buffer is >= 4 MB and the level differs: `deflateParams(L,
  strategy)`, the engine's DeflateBuffer, `deflateParams(level, strategy)`, read back (a mismatch or an error stops all
  switching for the session). `strm->msg` is put back after each deflateParams (a 1..3 <-> 4..9 switch runs a no-op
  `deflate(Z_BLOCK)` that sets it to "buffer error"). The stream's own level = no switch (the burst is only logged).
- hook.log, one line per Flush with a big buffer (first 50, then every 100th): buffers >= 4 MB, MB in -> out, their
  deflate ms, level and stream level, and the whole SendQueue flush (ms, buffers, MB, deflate ms, send + rest ms).
- Offline test `hook\test\build_join_zlib_test.cmd <dll COPY> <server_state.bin> <net_frames.bin>` (join_zlib_test.cpp):
  PASS 5,108 checks; 11 mutants (join_zlib_mutants.ps1) all FAIL as they should, among them the switch back removed,
  the switch back to a fixed 9, and the switch back + the hook's own read-back removed (these three also fail in part C
  alone, on the engine's own zlib: 15 / 4 / 15 failures). Part C drives one z_stream per
  case through `jz::deflate_buffer` with the engine's OWN DeflateBuffer and deflateParams: 100 steady updates (net
  capture), a burst of 3 x 16 MB + an exactly-4 MB + a 4 MB - 1 buffer of the 1794725303089 join payload, 100 steady,
  2 x 16 MB, 100 steady (307 buffers, 101.8 MB). Every buffer inflates byte-identical; after every buffer the level,
  strategy, table fields and msg equal those of a stream that never switched; deflateParams ran exactly twice per
  switched buffer and never otherwise; total_in / total_out equal the chunks' sums; within one compress family the
  compressed bytes equal the never-switched stream's for every unswitched buffer and an all-L stream's for switched ones.
  Big-buffer deflate on that sequence (6 buffers, 84 MB, offline):

  | stream / join_zlib_level | ms | MB out |
  |---|---|---|
  | Standard 9 / off or 9 | 3,247 | 13.54 |
  | 9 / 6 | 1,163 (-64 %) | 13.72 (+1.4 %) |
  | 9 / 4 | 608 (-81 %) | 14.85 (+9.7 %) |
  | 9 / 1 | 427 (-87 %) | 16.87 (+24.6 %) |
  | Enhanced 6 / 9 (upward) | 1,151 -> 3,214 | 13.72 -> 13.54 |
  | 6 / 3 | 1,151 -> 527 | +13.2 % |
  | strategy 1, 9 / 6 | 3,311 -> 1,199 | +1.5 % |
- In-game check (not done; needs a remote client whose transport compresses, section 5): host on main + this branch
  with `join_zlib_level=6`; hook.log must show the two "hooked ... (join_zlib)" lines and, at the join, one "burst" line
  (~7 buffers, ~100 MB in); the joiner loads, no inflate error, no disconnect, 0 script errors; the host's freeze vs the
  user's log (2213 ms + ~2.85 s). Optional reference run with `join_zlib_level=9` on a Standard stream: same line, no
  switch (the Steam send's share shows in "send + rest").
