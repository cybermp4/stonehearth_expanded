// dobj_drop.h - dobj_drop_last (default on, with dobj_cache_drop=2): the DataObject protobuf cache drop waits for the
// LAST streaming client of the iteration, so with several clients one encode serves them all again.
//
// Background (docs\re_base_memory.md, docs\net_stream.md):
//  - lua::DataObject::SaveValue 0xE24630 in mode 2 (streaming) encodes a dirty DataStore's whole Lua data once into a
//    cache (this+0x60, dirty flag +0x98) and copies the cache into the message. Every client's streamer calls it for
//    every object changed in the iteration.
//  - dobj_cache_drop=2 (hk_dobj_save) destroys that cache right after each save and sets dirty again, so the cache does
//    not hold ~340 MB in single player.
//  - With K clients (the host's own local one plus remote players), each changed DataStore is then encoded K times per
//    iteration instead of once: our own multiplayer regression.
// The fix: Simulation::SendClientUpdates 0x780A50 sends to the clients in the order of the vector of
// shared_ptr<RemoteClient> at sim+0x12F0..0x12F8, one call of 0x7817C0(sim, &client, flowcheck) each. A client is
// streamed to only when it has a streamer (client+0xC0 != 0, 0x7A4C10) and its session state is 1 (client+0x60,
// 0x10FC530).
//  - hk_send_client marks whether the client being sent to is the last STREAMING one in that vector.
//  - hk_dobj_save keeps the cache (no drop) while a client that is not the last is being sent to.
//  - Everywhere else it drops as before: in the last client's send, and outside any client send.
// Why it is exact:
//  - A drop only empties the cache and sets dirty, so the next save encodes the same Lua table again.
//  - The cache is only reused while dirty is clear, and every modify (0xAB7290) sets dirty.
//  - So every client gets the bytes stock would send, whatever is dropped when.
//  - Only the number of encodes (CPU) and the time a cache lives (memory) change.
// Memory:
//  - While no client skips an iteration, all caches are dropped in the last send of each iteration, as before.
//  - A client that skips iterations (flow control, network.max_sequence_skew) changes that. If it is a later client,
//    the earlier clients' caches stay until it sends those objects itself. If it is a middle client catching up, its
//    re-encodes stay until the object's next change reaches the last client.
//  - Either way it is never more than stock, which keeps every cache.
#pragma once
#include <cstdint>

namespace dobjdrop {

// engine layout (stonehearthd.dll 1.1.0.949)
static const uint32_t kSimClientsBegin = 0x12F0, kSimClientsEnd = 0x12F8;   // std::vector<std::shared_ptr<RemoteClient>>
static const uint32_t kClientStreamer = 0xC0, kClientSession = 0x60;

inline bool is_streaming(uint64_t client) {
    return client != 0 && *(const uint64_t*)(client + kClientStreamer) != 0 && *(const int32_t*)(client + kClientSession) == 1;
}

// true when `me` is the last client in the vector that will be streamed to, or `me` is not in it (a send from
// anywhere else keeps the old behaviour: drop at once). A vector that does not look like one (end before begin, not a
// multiple of 16 bytes, more than 4096 clients) also gives true.
inline bool last_streaming(uint64_t sim, uint64_t me) {
    const uint64_t b = *(const uint64_t*)(sim + kSimClientsBegin), e = *(const uint64_t*)(sim + kSimClientsEnd);
    if (me == 0 || b == 0 || e < b || ((e - b) & 15) != 0 || (e - b) / 16 > 4096) return true;
    uint64_t p = b;
    for (; p < e; p += 16) if (*(const uint64_t*)p == me) break;
    if (p >= e) return true;
    for (p += 16; p < e; p += 16) if (is_streaming(*(const uint64_t*)p)) return false;
    return true;
}

// the send state (server thread only): depth > 0 while 0x7817C0 runs; last = that client is the last streaming one
struct SendState { int depth = 0; bool last = true; };

// hk_send_client's scope: enters one per-client send, and restores the state it found when it leaves. That includes
// leaving by a C++ exception thrown through the engine's send: the hook is built with /EHsc, so this destructor runs
// while the exception unwinds. Otherwise depth would stay above 0 with last false, and every cache would be kept for
// the rest of the game (stock's memory).
struct SendScope {
    SendState& state;
    const SendState saved;
    SendScope(SendState& s, bool last) : state(s), saved(s) { state.depth = saved.depth + 1; state.last = last; }
    ~SendScope() { state = saved; }
    SendScope(const SendScope&) = delete;
    SendScope& operator=(const SendScope&) = delete;
};

// hk_dobj_save, mode 2: drop the cache now? (dropOn = dobj_cache_drop >= 2, lastOn = dobj_drop_last)
inline bool drop_now(bool dropOn, bool lastOn, const SendState& s) {
    if (!dropOn) return false;
    if (!lastOn) return true;
    return s.depth <= 0 || s.last;
}

}  // namespace dobjdrop
