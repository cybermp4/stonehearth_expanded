// join_zlib.h - join_zlib_level (docs\join_freeze.md fix A): the host's freeze when a player joins a multiplayer game.
// At a join the host's streamer encodes the whole world into ONE update (~100 MB on the user's save, framed into 16 MB
// SendQueue buffers); SendQueue::Flush then deflates every buffer on the simulation thread at the connection's level
// (Standard 9 = stock / Enhanced 6, net_zlib.h) - about 2.5 s of the ~5 s freeze - and hands it to the transport.
// join_zlib_level = L (1..9): a send buffer of kMinBytes (4 MB) or more is deflated at L instead. The engine's own zlib
// 1.2.8 deflateParams (0x112A0F0, linked in but unreferenced) switches the connection's z_stream to (L, its strategy)
// right before DeflateBuffer and back to (its level, its strategy) right after, so every later update is compressed
// as before. Steady updates are ~60 KB, big ones a few hundred KB: only join bursts reach 4 MB. 0 = off (the default
// until the user decides): nothing is hooked. A level equal to the stream's = no switch, the burst is only logged.
// Exact: a zlib stream stays one valid stream across deflateParams (zlib's documented API), so the joiner's inflate
// gives the same bytes; hook\test\join_zlib_test.cpp drives the engine's own DeflateBuffer through deflate_buffer()
// below over many buffers and levels and inflates every chunk. Within levels 4..9 (one compress function,
// deflate_slow) a switch only writes the level fields; to or from 1..3 deflateParams first calls deflate(strm,
// Z_BLOCK), which here finds no input and no pending output (the last deflate(Z_SYNC_FLUSH) flushed everything) and
// returns Z_BUF_ERROR, taken as Z_OK, without writing a byte - but it sets strm->msg = "buffer error": put back here.
//
// Engine facts (stonehearthd.dll 1.1.0.949 x64; decompile radiant__protocol__SendQueue.c, _global_004.c, _global_008.c;
// the bytes and hashes below are checked before anything is hooked):
// - SendQueue::DeflateBuffer 0x69E210 (weak_ptr<Transport>* rcx, z_stream* rdx, in r8, in_len r9d, out [rsp+28h],
//   out_cap [rsp+30h]) -> compressed bytes (0 on an error, which it reports on the transport): stores next_in, avail_in,
//   next_out, avail_out, then, if in_len != 0, deflate(strm, 2 = Z_SYNC_FLUSH) through thunk 0x5A9A7 -> 0x1128D50.
//   Its one caller: SendQueue::Flush at 0x69EE13 (through thunk 0xB0FF), per queued buffer when the transport's IsLocal
//   (vtable +0x38) is false: strm = SendQueue+0x90, in = the buffer, in_len = its used bytes (+0x2001408), out =
//   buffer+0x1000000, out_cap 0x1001406.
// - SendQueue::Flush 0x69E900 (shared_ptr<SendQueue> by value: rcx only; callers RemoteClient::FlushSendQueue 0x7A4BA0
//   and two on the client side): for every buffer, DeflateBuffer and the transport's Send (vtable +0x28; Steam: the
//   SendP2PPacket loop, synchronous).
// - The z_stream: operator new(0x58) + memset 0 in the SendQueue constructor 0x69D1A0, deflateInit2_(level 9 (or
//   net_zlib_level's), Z_DEFLATED, 15, 9, strategy 0); never ended. strm->state +0x28, strm->msg +0x20, avail_in +0x08;
//   state->strm +0x00 (set by deflateInit2_), level +0xAC, strategy +0xB0.
// - zlib 1.2.8 deflateParams 0x112A0F0 (strm, level, strategy): -2 unless strm and state are set, level (-1 = 6) <= 9
//   and strategy <= 4; deflate(strm, Z_BLOCK) when (the strategy or the level's compress function changes) and
//   total_in != 0, Z_BUF_ERROR with pending (+0x28 of the state) 0 -> Z_OK; on a level change max_lazy +0xA8,
//   good +0xB4, nice +0xB8, max_chain +0xA4 from the configuration table 0x1CBBF30 and the level +0xAC; the strategy +0xB0.
#pragma once
#include <cstdint>
#include <cstdio>
#include <cstring>

namespace jz {
static const uint32_t kRvaDeflateBuffer = 0x69E210, kRvaFlush = 0x69E900, kRvaDeflateParams = 0x112A0F0;
static const uint32_t kRvaDeflate = 0x1128D50, kRvaDeflateThunk = 0x5A9A7, kRvaDeflateCall = 0x69E260;
static const uint32_t kRvaFlushCall = 0x69EE13, kRvaDeflateBufferThunk = 0xB0FF, kFlushSize = 3851;
static const size_t kDeflateBufferStolen = 8;   // mov rax,rsp / push rdi / sub rsp,60h (whole, none RIP-relative)
static const size_t kFlushStolen = 5;           // mov [rsp+8],rcx

// DeflateBuffer's prologue (install_hook compares these 16 bytes) and, as an FNV-1a 64 hash (the engine's code stays out
// of this file), its first 0x55 bytes: through the deflate call at 0x69E260 (E8 rel32 -> the thunk 0x5A9A7)
static const uint8_t kDeflateBufferHead[16] = { 0x48,0x8B,0xC4,0x57,0x48,0x83,0xEC,0x60,0x48,0xC7,0x40,0xB8,0xFE,0xFF,0xFF,0xFF };
static const size_t kDeflateBufferBodyLen = 0x55;
static const uint64_t kDeflateBufferBodyHash = 0x8327DA0088199F14ull;
static const uint8_t kFlushHead[16] = { 0x48,0x89,0x4C,0x24,0x08,0x55,0x53,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41 };
static const uint8_t kDeflateHead[16] = { 0x40,0x53,0x57,0x41,0x56,0x48,0x83,0xEC,0x20,0x44,0x8B,0xF2,0x48,0x8B,0xF9,0x48 };
// the whole of zlib's deflateParams, 298 bytes, as an FNV-1a 64 hash (its references - the configuration table, the
// deflate thunk - are rel32, so the bytes do not depend on where the image loads)
static const size_t kDeflateParamsLen = 298;
static const uint64_t kDeflateParamsHash = 0x391E857ACB02E1C8ull;

static const uint32_t kMinBytes = 4u << 20;     // a send buffer this big or bigger = a join burst
static const size_t kStrmAvailIn = 0x08, kStrmMsg = 0x20, kStrmState = 0x28;
static const size_t kStLevel = 0xAC, kStStrategy = 0xB0;

// features.ini join_zlib_level: 1..9 = that level for big buffers; anything else = 0 = off
inline int feat_value(long v) { return (v >= 1 && v <= 9) ? (int)v : 0; }
inline bool on(int feat) { return feat >= 1 && feat <= 9; }

inline uint64_t fnv1a64(const uint8_t* p, size_t n) {
    uint64_t h = 14695981039346656037ull;
    for (size_t i = 0; i < n; i++) { h ^= p[i]; h *= 1099511628211ull; }
    return h;
}

// The engine code this relies on (rva_to_ptr maps an RVA into the mapped image or the file's bytes; it may return
// nullptr). nullptr = all as expected, else what differs (then nothing may be hooked).
template <class F> inline const char* check_image(F rva_to_ptr) {
    auto same = [&](uint32_t rva, const uint8_t* want, size_t n) { const uint8_t* p = rva_to_ptr(rva); return p && memcmp(p, want, n) == 0; };
    auto hashed = [&](uint32_t rva, size_t n, uint64_t want) { const uint8_t* p = rva_to_ptr(rva); return p && fnv1a64(p, n) == want; };
    auto e9_to = [&](uint32_t rva, uint32_t target) {
        const uint8_t* p = rva_to_ptr(rva);
        return p && p[0] == 0xE9 && rva + 5 + (uint32_t)*(const int32_t*)(p + 1) == target;
    };
    auto e8_to = [&](uint32_t rva, uint32_t target) {
        const uint8_t* p = rva_to_ptr(rva);
        return p && p[0] == 0xE8 && rva + 5 + (uint32_t)*(const int32_t*)(p + 1) == target;
    };
    if (!same(kRvaDeflateBuffer, kDeflateBufferHead, sizeof(kDeflateBufferHead)) || !hashed(kRvaDeflateBuffer, kDeflateBufferBodyLen, kDeflateBufferBodyHash)) return "SendQueue::DeflateBuffer 0x69E210 differs";
    if (!e8_to(kRvaDeflateCall, kRvaDeflateThunk) || !e9_to(kRvaDeflateThunk, kRvaDeflate)) return "DeflateBuffer's deflate call (0x69E260 -> 0x5A9A7 -> 0x1128D50) differs";
    if (!same(kRvaDeflate, kDeflateHead, sizeof(kDeflateHead))) return "zlib deflate 0x1128D50 differs";
    if (!same(kRvaFlush, kFlushHead, sizeof(kFlushHead))) return "SendQueue::Flush 0x69E900 differs";
    if (!e8_to(kRvaFlushCall, kRvaDeflateBufferThunk) || !e9_to(kRvaDeflateBufferThunk, kRvaDeflateBuffer)) return "Flush's DeflateBuffer call (0x69EE13 -> 0xB0FF -> 0x69E210) differs";
    if (!hashed(kRvaDeflateParams, kDeflateParamsLen, kDeflateParamsHash)) return "zlib deflateParams 0x112A0F0 differs";
    return nullptr;
}

// The stream's level and strategy. false: not the zlib 1.2.8 deflate state this expects (state->strm must point back
// at strm) or a value out of range - then the stream is left alone.
inline bool read_level(const void* strm, int* level, int* strategy) {
    if (!strm) return false;
    const uint8_t* st = *(const uint8_t* const*)((const uint8_t*)strm + kStrmState);
    if (!st || *(const void* const*)st != strm) return false;
    *level = *(const int32_t*)(st + kStLevel);
    *strategy = *(const int32_t*)(st + kStStrategy);
    return *level >= 1 && *level <= 9 && *strategy >= 0 && *strategy <= 4;
}

// The level for this buffer; -1 = leave the stream as it is (the stock path).
inline int pick(int feat, uint64_t inLen, int level, int strategy) {
    if (!on(feat) || inLen < kMinBytes) return -1;
    if (level < 1 || level > 9 || strategy < 0 || strategy > 4) return -1;
    return feat == level ? -1 : feat;
}

typedef int (*deflate_buffer_t)(void* transport, void* strm, const uint8_t* in, uint64_t inLen, uint8_t* out, int outCap);
typedef int (*deflate_params_t)(void* strm, int level, int strategy);
struct Engine { deflate_buffer_t orig; deflate_params_t params; };

// One SendQueue::Flush (or one DeflateBuffer call outside a hooked Flush).
struct Totals {
    uint32_t buffers, big;          // buffers deflated (in_len != 0); of them >= kMinBytes
    uint64_t in, out, bigIn, bigOut;
    int64_t ticks, bigTicks;        // DeflateBuffer time (clock ticks), all / big buffers
    int level, normal;              // the last big buffer's level and the stream's own
    uint32_t switched, failed;      // big buffers deflated at a switched level; switches that went wrong
};

// deflateParams with strm->msg kept (a 1..3 <-> 4..9 switch runs deflate(Z_BLOCK), which sets it to "buffer error")
inline bool set_level(const Engine& e, void* strm, int level, int strategy) {
    const char** msg = (const char**)((uint8_t*)strm + kStrmMsg);
    const char* keep = *msg;
    const int r = e.params(strm, level, strategy);
    *msg = keep;
    return r == 0;
}

// The DeflateBuffer detour's body. feat = join_zlib_level; *stop != 0 = no more switches (an earlier one went wrong);
// now() = a clock in ticks. Switches only a quiet stream (nothing left in avail_in from its last deflate), and always
// switches back, then reads the level and strategy back.
template <class Now>
inline int deflate_buffer(const Engine& e, int feat, Totals& t, volatile long* stop, Now now,
                          void* tw, void* strm, const uint8_t* in, uint64_t inLen, uint8_t* out, int outCap) {
    int level = 0, strategy = 0;
    const bool known = read_level(strm, &level, &strategy);
    const int L = (known && !*stop && *(const uint32_t*)((const uint8_t*)strm + kStrmAvailIn) == 0) ? pick(feat, inLen, level, strategy) : -1;
    const int64_t t0 = now();
    bool ok = true;
    if (L > 0) ok = set_level(e, strm, L, strategy);
    const int r = e.orig(tw, strm, in, inLen, out, outCap);
    if (L > 0) {
        ok = set_level(e, strm, level, strategy) && ok;
        int l2 = -1, s2 = -1;
        if (!read_level(strm, &l2, &s2) || l2 != level || s2 != strategy) ok = false;
        if (ok) t.switched++;
        else { t.failed++; *stop = 1; }
    }
    const int64_t dt = now() - t0;
    const uint64_t got = r > 0 ? (uint64_t)r : 0;
    if (inLen) { t.buffers++; t.in += inLen; t.out += got; t.ticks += dt; }
    if (on(feat) && inLen >= kMinBytes) {
        t.big++; t.bigIn += inLen; t.bigOut += got; t.bigTicks += dt;
        t.level = L > 0 ? L : level; t.normal = level;
    }
    return r;
}

// hook.log: every burst up to 50, then every 100th (a busy server with huge updates would otherwise log each flush)
inline bool log_this(uint32_t burstNo) { return burstNo <= 50 || burstNo % 100 == 0; }

// The burst line. flushTicks < 0 = no Flush around it (that hook refused): the buffer alone.
inline int format_line(char* b, size_t cap, uint32_t burstNo, const Totals& t, int64_t flushTicks, double ticksPerMs) {
    const double mb = 1048576.0;
    int n = snprintf(b, cap, "join_zlib_level: burst %u: %u buffer(s) >= 4 MB, %.1f MB -> %.1f MB, deflate %.0f ms at level %d (stream level %d%s)",
                     burstNo, t.big, t.bigIn / mb, t.bigOut / mb, t.bigTicks / ticksPerMs, t.level, t.normal,
                     t.failed ? "; a switch FAILED, no more switches this session" : (t.switched ? ", switched back after each" : ", no switch"));
    if (n < 0 || (size_t)n >= cap) return n;
    if (flushTicks >= 0) {
        const double fms = flushTicks / ticksPerMs, dms = t.ticks / ticksPerMs;
        n += snprintf(b + n, cap - n, "; SendQueue flush %.0f ms total: %u buffer(s) %.1f MB -> %.1f MB, deflate %.0f ms, send + rest %.0f ms",
                      fms, t.buffers, t.in / mb, t.out / mb, dms, fms - dms);
    }
    return n;
}
}  // namespace jz
