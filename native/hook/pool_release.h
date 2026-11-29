// pool_release.h - luabind holder-pool fixes (docs\memory_flat_plan.md sections 5c and 6; branch pool-load-fixes).
//
// The engine's luabind holder allocator (0x62F330 allocate / 0x62F520 free) serves 33-511 B requests from boost::pools,
// one per request size (vector<pool*> at 0x183962818, indexed by size), under one boost::mutex (0x183962830).
// Pool layout (FUN_18062fda0 refill): [0] free list head (each free block's first 8 bytes = next), [1] newest chunk,
// [2] its size (blocks * block size + 16), [3] requested size, [4] next_size, [5] start size, [6] max_size (set: chunks
// stay small, e.g. 4.1 KB in the 56 B pool). Chunk trailer at chunk + size - 16: the previous chunk and its size; the
// oldest chunk's trailer is (0, 0). The engine counts the bytes held in the pools (0x1839627E0) and their peak (E8).
// A pool never returns a chunk, so the load-time peak of holders (~243 MB, runs 20261127_221420 / 6c33d21's analysis:
// the first fills of the spatial caches push entities through 56 B holders faster than the Lua GC frees them) stays
// committed for the whole session; 40-60 % of it is used afterwards.
//
//  pool_chunk_release=1 (P1, ON by default since 2026-11-28): a pass on the hook's snapshot thread, under the pool's own mutex, releases
//      every chunk whose blocks are ALL on the free list: those blocks leave the free list, the chunk leaves the chunk
//      list and goes back through the engine's operator delete (the chunks come from its operator new). Live holders do
//      not move; the pools keep working as before (a later burst simply grows them again). First pass 180 s after the
//      pools start filling, then a check every 600 s: a full pass (it walks every free block under the lock) only while
//      capacity - live >= 32 MB, and after the first pass only when that idle part grew by 32 MB since (run
//      20261128_043437 at ~6 min: 21,501 of 62,168 chunks of the 56 B pool wholly free = 84 MB; 3.06 M free blocks).
//      Exact: allocator memory only.
//  gc_load_burst=<seconds> (P2, off by default; GC-timing class): when the pools start filling (live > 1 MB), the
//      server Lua state's collector runs at pause 100 / stepmul 1000 for that many seconds (1 = 180 s), then its own
//      values come back. The burst's garbage holders are collected sooner, so the pools peak lower. Same logic, only
//      GC timing (finalizers of collected userdata run earlier).
#pragma once
#include <cstdint>
#include <vector>
#include <algorithm>
#include <numeric>

namespace prc {
struct Stats {
    uint64_t pools = 0, chunks = 0, capacity = 0, freedChunks = 0, freedBytes = 0, freeBefore = 0, freeAfter = 0;
    bool aborted = false; const char* why = "";
};
inline uint64_t block_size(const uint64_t* pool) { uint64_t bs = pool[3] < 8 ? 8 : pool[3]; if (bs & 7) bs += 8 - (bs & 7); return bs; }
// capacity of one pool (chunk list walk only; cheap)
inline uint64_t pool_capacity(const uint64_t* pool, uint64_t* chunks) {
    uint64_t cap = 0, n = 0, ck = pool[1], cs = pool[2];
    while (ck && cs > 16 && n < 4000000) { cap += cs; n++; const uint64_t* tr = (const uint64_t*)(ck + cs - 16); ck = tr[0]; cs = tr[1]; }
    if (chunks) *chunks += n;
    return cap;
}
// Release every wholly free chunk of one pool. The caller holds the pool's mutex. freeChunk(void*) returns a chunk.
// Any inconsistency (a free block outside the chunks, a free list longer than the pool) changes NOTHING (st.aborted).
template <class FreeFn>
inline void release_pool(uint64_t* pool, FreeFn freeChunk, Stats& st, size_t maxChunks = 4000000) {
    const uint64_t bs = block_size(pool);
    std::vector<uint64_t> start, size;                     // chunk list order (newest first)
    for (uint64_t ck = pool[1], cs = pool[2]; ck && cs > 16;) {
        if (start.size() >= maxChunks) { st.aborted = true; st.why = "too many chunks"; return; }
        start.push_back(ck); size.push_back(cs);
        const uint64_t* tr = (const uint64_t*)(ck + cs - 16); ck = tr[0]; cs = tr[1];
    }
    const size_t m = start.size();
    if (!m) return;
    st.pools++; st.chunks += m;
    for (size_t k = 0; k < m; k++) st.capacity += size[k];
    std::vector<uint32_t> order(m); std::iota(order.begin(), order.end(), 0u);
    std::sort(order.begin(), order.end(), [&](uint32_t a, uint32_t b) { return start[a] < start[b]; });
    std::vector<uint64_t> sorted(m); for (size_t i = 0; i < m; i++) sorted[i] = start[order[i]];
    uint64_t maxNodes = 0; for (size_t k = 0; k < m; k++) maxNodes += (size[k] - 16) / bs;
    auto find = [&](uint64_t node) -> int64_t {            // chunk (list index) holding this block start, or -1
        auto it = std::upper_bound(sorted.begin(), sorted.end(), node);
        if (it == sorted.begin()) return -1;
        const uint32_t c = order[(size_t)(it - sorted.begin()) - 1];
        const uint64_t off = node - start[c], blocks = (size[c] - 16) / bs;
        if (off >= blocks * bs || off % bs) return -1;
        return c;
    };
    // pass 1: free blocks per chunk (and each node's chunk, for pass 2)
    std::vector<uint32_t> freeCnt(m, 0), nodeChunk;
    nodeChunk.reserve((size_t)std::min<uint64_t>(maxNodes, 1u << 22));
    for (uint64_t node = pool[0]; node; node = *(const uint64_t*)node) {
        if (nodeChunk.size() >= maxNodes) { st.aborted = true; st.why = "free list longer than the pool"; return; }
        const int64_t c = find(node);
        if (c < 0) { st.aborted = true; st.why = "free block outside the chunks"; return; }
        freeCnt[(size_t)c]++; nodeChunk.push_back((uint32_t)c);
    }
    st.freeBefore += nodeChunk.size();
    std::vector<uint8_t> full(m, 0); size_t nFull = 0;
    for (size_t k = 0; k < m; k++) { const uint64_t blocks = (size[k] - 16) / bs; if (blocks && freeCnt[k] == blocks) { full[k] = 1; nFull++; } }
    if (!nFull) { st.freeAfter += nodeChunk.size(); return; }
    // pass 2: the free list without the blocks of the full chunks (same order)
    uint64_t head = 0; uint64_t* link = &head; uint64_t kept = 0; size_t i = 0;
    for (uint64_t node = pool[0]; node; i++) {
        const uint64_t next = *(const uint64_t*)node;
        if (!full[nodeChunk[i]]) { *link = node; link = (uint64_t*)node; kept++; }
        node = next;
    }
    *link = 0; pool[0] = head; st.freeAfter += kept;
    // the chunk list without the full chunks (same order; the last kept chunk's trailer ends the list)
    uint64_t prevStart = 0, prevSize = 0;
    for (size_t k = 0; k < m; k++) {
        if (full[k]) continue;
        if (!prevStart) { pool[1] = start[k]; pool[2] = size[k]; }
        else { uint64_t* tr = (uint64_t*)(prevStart + prevSize - 16); tr[0] = start[k]; tr[1] = size[k]; }
        prevStart = start[k]; prevSize = size[k];
    }
    if (!prevStart) { pool[1] = 0; pool[2] = 0; }
    else { uint64_t* tr = (uint64_t*)(prevStart + prevSize - 16); tr[0] = 0; tr[1] = 0; }
    for (size_t k = 0; k < m; k++) if (full[k]) { freeChunk((void*)start[k]); st.freedChunks++; st.freedBytes += size[k]; }
}
}  // namespace prc

#ifndef PRC_TEST
// ---- engine glue (stonehearth_expanded.cpp includes this after logf / g_feat / p_lua_gc / ms_since_start)
static const uint32_t kRvaHolderAlloc = 0x62F330, kRvaLockUnique = 0x19ECB0, kRvaMutexEvent = 0x19DAB0;
static const uint64_t kVaPoolLive = 0x1839627E0, kVaPoolPeak = 0x1839627E8, kVaPoolFlag = 0x1839627F8, kVaPoolVec = 0x183962818,
                      kVaPoolMutex = 0x183962830;
static const uint8_t kHolderAllocHead[32] = { 0x40,0x53,0x48,0x83,0xEC,0x40,0x48,0xC7,0x44,0x24,0x20,0xFE,0xFF,0xFF,0xFF,0x48,
                                              0x8B,0xDA,0x48,0x89,0x51,0x38,0x48,0x83,0xFA,0x20,0x77,0x09,0x48,0x8D,0x41,0x08 };
static const uint8_t kLockUniqueHead[16] = { 0x40,0x55,0x48,0x8D,0x6C,0x24,0xA9,0x48,0x81,0xEC,0xB0,0x00,0x00,0x00,0x48,0xC7 };
static const uint8_t kMutexEventHead[16] = { 0x40,0x53,0x48,0x83,0xEC,0x20,0x48,0x8B,0x41,0x08,0x48,0x8B,0xD9,0x48,0x85,0xC0 };
static bool g_prcAddrOk;                         // pool globals + lock helpers verified against this engine build
static volatile uint64_t* g_prcLive; static volatile uint64_t* g_prcPeak; static volatile uint8_t* g_prcFlag;
static uint64_t* g_prcVec; static volatile LONG* g_prcMutex;
typedef void (*prc_lock_t)(void* uniqueLock); typedef HANDLE (*prc_event_t)(void* mutex); typedef void (*prc_delete_t)(void*);
static prc_lock_t g_prcLock; static prc_event_t g_prcEvent; static prc_delete_t g_prcDelete;
static bool prc_rip_ok(uint8_t* eng, uint32_t at, uint32_t insnEnd, uint64_t va) {   // RIP-relative operand at fn+at -> va
    const uint8_t* p = eng + kRvaHolderAlloc + at;
    return p + insnEnd + *(const int32_t*)p == eng + (va - 0x180000000ull);
}
static bool prc_validate(uint8_t* eng) {
    if (g_prcAddrOk) return true;
    const char* bad = nullptr;
    if (memcmp(eng + kRvaHolderAlloc, kHolderAllocHead, sizeof(kHolderAllocHead)) != 0) bad = "holder allocate 0x62F330";
    else if (!prc_rip_ok(eng, 0x4E, 4, kVaPoolMutex) || !prc_rip_ok(eng, 0x9D, 4, kVaPoolVec) || !prc_rip_ok(eng, 0x69, 4, kVaPoolLive) ||
             !prc_rip_ok(eng, 0x40, 5, kVaPoolFlag) || !prc_rip_ok(eng, 0x81, 4, kVaPoolPeak)) bad = "pool global references in 0x62F330";
    else if (memcmp(eng + kRvaLockUnique, kLockUniqueHead, sizeof(kLockUniqueHead)) != 0) bad = "unique_lock 0x19ECB0";
    else if (memcmp(eng + kRvaMutexEvent, kMutexEventHead, sizeof(kMutexEventHead)) != 0) bad = "mutex event 0x19DAB0";
    else if (eng[kRvaOpDelete] != 0xE9) bad = "operator delete thunk";
    if (bad) { logf("REFUSED luabind pool fixes (pool_chunk_release / gc_load_burst): %s differs from the 1.1.0.949 build", bad); return false; }
    auto va = [&](uint64_t v) { return eng + (v - 0x180000000ull); };
    g_prcLive = (volatile uint64_t*)va(kVaPoolLive); g_prcPeak = (volatile uint64_t*)va(kVaPoolPeak); g_prcFlag = (volatile uint8_t*)va(kVaPoolFlag);
    g_prcVec = (uint64_t*)va(kVaPoolVec); g_prcMutex = (volatile LONG*)va(kVaPoolMutex);
    g_prcLock = (prc_lock_t)(eng + kRvaLockUnique); g_prcEvent = (prc_event_t)(eng + kRvaMutexEvent); g_prcDelete = (prc_delete_t)(eng + kRvaOpDelete);
    g_prcAddrOk = true;
    return true;
}
// boost::basic_timed_mutex::unlock, as the engine inlines it after 0x62F330 / 0x62F520
static void prc_unlock() {
    const LONG old = InterlockedExchangeAdd(g_prcMutex, (LONG)0x80000000);
    if (!(old & 0x40000000) && old > (LONG)0x80000000) {
        if (!_interlockedbittestandset(g_prcMutex, 30)) SetEvent(g_prcEvent((void*)g_prcMutex));
    }
}
// ---- P1 pool_chunk_release (snapshot thread, every 10 s)
static double g_prcStartMs, g_prcNextMs; static unsigned g_prcPasses; static uint64_t g_prcFreedTotal;
static uint64_t g_prcIdleAfter = ~0ull;   // capacity - live after the last full pass: later passes run only when it grew 32 MB
static void prc_pass() {
    struct { void* m; bool owns; } ul = { (void*)g_prcMutex, false };
    LARGE_INTEGER a, b; QueryPerformanceCounter(&a);
    g_prcLock(&ul);
    prc::Stats st; uint64_t cap = 0, chunks = 0, live = *g_prcLive; bool skipped = false;
    const uint64_t vb = g_prcVec[0], ve = g_prcVec[1];
    std::vector<uint64_t*> pools;
    if (vb && ve > vb && (ve - vb) / 8 <= 4096) {
        for (uint64_t p = vb; p < ve; p += 8) { uint64_t* pool = *(uint64_t**)p; if (pool && std::find(pools.begin(), pools.end(), pool) == pools.end()) pools.push_back(pool); }
        for (uint64_t* pool : pools) cap += prc::pool_capacity(pool, &chunks);
        // a full pass walks every free block under the lock: only when there is >= 32 MB idle, and after the first pass only
        // when the idle part grew by 32 MB since (partly used chunks stay idle; walking them again releases nothing)
        const uint64_t idle = cap > live ? cap - live : 0;
        if (idle < (32ull << 20) || (g_prcIdleAfter != ~0ull && idle < g_prcIdleAfter + (32ull << 20))) skipped = true;
        else {
            for (uint64_t* pool : pools) { prc::release_pool(pool, [](void* c) { g_prcDelete(c); }, st); if (st.aborted) break; }
            const uint64_t capAfter = cap - st.freedBytes; g_prcIdleAfter = capAfter > live ? capAfter - live : 0;
        }
    }
    prc_unlock();
    QueryPerformanceCounter(&b);
    g_prcPasses++; g_prcFreedTotal += st.freedBytes;
    const double MB = 1.0 / 1048576.0;
    if (skipped)
        logf("pool_chunk_release: pass %u skipped (pools %zu, capacity %.1f MB, live %.1f MB: idle under 32 MB, or not 32 MB more than after the last pass), lock %.1f ms",
             g_prcPasses, pools.size(), cap * MB, live * MB, ticks_to_ms(b.QuadPart - a.QuadPart));
    else
        logf("pool_chunk_release: pass %u: pools %llu, chunks %llu, capacity %.1f MB, live %.1f MB; released %llu chunks = %.1f MB (free blocks %llu -> %llu)%s%s; lock %.1f ms; released in all %.1f MB",
             g_prcPasses, (unsigned long long)st.pools, (unsigned long long)st.chunks, st.capacity * MB, live * MB, (unsigned long long)st.freedChunks, st.freedBytes * MB,
             (unsigned long long)st.freeBefore, (unsigned long long)st.freeAfter, st.aborted ? "; ABORTED, nothing changed in the last pool: " : "", st.aborted ? st.why : "",
             ticks_to_ms(b.QuadPart - a.QuadPart), g_prcFreedTotal * MB);
}
static void prc_tick() {   // snapshot thread
    if (!g_prcAddrOk || g_feat.poolChunkRelease <= 0) return;
    const double now = ms_since_start();
    if (g_prcStartMs == 0) { if (*g_prcLive > (1ull << 20)) { g_prcStartMs = now; g_prcNextMs = now + 180000.0; logf("pool_chunk_release: holder pools started filling (%.1f MB); first pass in 180 s, then every 600 s", *g_prcLive / 1048576.0); } return; }
    if (now < g_prcNextMs) return;
    g_prcNextMs = now + 600000.0;
    prc_pass();
}
// ---- P2 gc_load_burst (server thread, from hk_gc_loop_call)
static int g_glbState; static double g_glbT0; static int g_glbOldPause, g_glbOldStep;
static void glb_step(void* L) {
    if (!L || !p_lua_gc || !g_prcAddrOk) return;
    const double now = ms_since_start();
    if (g_glbState == 0) {
        if (*g_prcLive <= (1ull << 20)) return;
        g_glbOldPause = p_lua_gc((lua_State*)L, 6 /* LUA_GCSETPAUSE */, 100);
        g_glbOldStep = p_lua_gc((lua_State*)L, 7 /* LUA_GCSETSTEPMUL */, 1000);
        g_glbT0 = now; g_glbState = 1;
        logf("gc_load_burst: holder pools filling (%.1f MB): server Lua GC pause %d -> 100, stepmul %d -> 1000 for %d s",
             *g_prcLive / 1048576.0, g_glbOldPause, g_glbOldStep, g_feat.gcLoadBurst == 1 ? 180 : g_feat.gcLoadBurst);
    } else if (g_glbState == 1 && now - g_glbT0 >= 1000.0 * (g_feat.gcLoadBurst == 1 ? 180 : g_feat.gcLoadBurst)) {
        p_lua_gc((lua_State*)L, 6, g_glbOldPause); p_lua_gc((lua_State*)L, 7, g_glbOldStep);
        g_glbState = 2;
        logf("gc_load_burst: done, pause / stepmul back to %d / %d; holder pools now %.1f MB, peak %.1f MB", g_glbOldPause, g_glbOldStep,
             *g_prcLive / 1048576.0, *g_prcPeak / 1048576.0);
    }
}
#endif
