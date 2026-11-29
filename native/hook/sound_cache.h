// sound_cache.h - D4: cap on the AudioManager's decoded-sound cache (sound_cache_cap_mb; branch sound-cache-cap).
// Included by stonehearth_expanded.cpp (needs install_hook, logf, ms_since_start, ticks_to_ms, g_engBase, g_feat).
//
// The client's AudioManager (singleton 0x1823F4DC0, made by 0x18021F500, object 0x230 bytes) keeps every sound effect
// it ever decoded: AM+0x08 = MSVC 2015 unordered_map<std::string track, sf::SoundBuffer*>, filled only by AcquireSound
// 0x1807D4940 (a NULL value -> operator new(0x38) + SoundBuffer() + loadFromStream; a failed load deletes the buffer and
// leaves the node NULL); nothing erases from it (AcquireSound, the memory report 0x1807D5510 - which reads every value
// without a NULL check - and the destructor 0x1807D3DC0 are its only users). ~145 MB plateau in a 105-hearthling base-game
// run (20261118_012823); 163 MB and still +0.5 MB/min after 80 min on the 200 save (20261127_221420). Callers get a copy
// of a SoundEntry (shared_ptr<sf::Sound>), never the buffer pointer; music / ambient are streamed (sf::Music), not cached.
//
// sound_cache_cap_mb=<MB> (0 = off, the default: a LIMITER, an evicted sound is read from disk again = a hitch):
//   AcquireSound is hooked to stamp each track's last use (a 64-bit FNV-1a of the track -> ms; a collision can only make
//   a sound look MORE recently used, i.e. kept). AudioManager::Update 0x1807D5F10 (client main loop 0x180261B70, once
//   per frame, the only thread that touches the map: no lock) runs a pass every 30 s before the engine's own update:
//   walk the map, sum 4 bytes per sample over the decoded buffers (SFML's Int16 copy + OpenAL's), and when that passes
//   the cap, free buffers that no sf::Sound is attached to (SoundBuffer::m_sounds empty: covers playing, paused, the
//   acquired-not-yet-played "paused" ones of the entry build 0x1807D38D0, and stopped-but-held sounds) and that nobody
//   acquired for sound_cache_idle_min minutes (default 10; never acquired since the hook started = idle since then),
//   least recently used first, down to 90 % of the cap (at most 256 per pass). A buffer goes exactly as the engine
//   destroys its own: ~SoundBuffer (sfml-audio-2.dll export), then the engine's operator delete 0x180002978 (what
//   AcquireSound's failed load and the destructor pair with operator new(0x38)); then its node is erased with the
//   engine's own _Hash::erase 0x180286AF0 (the AM+0xF8 unordered_map<string,int>'s erase: same _Hash layout, same FNV-1a
//   string hash, same 0x38-byte node; it fixes the bucket range, unlinks, destroys the key, frees the node), so no NULL
//   node is left behind. The next AcquireSound of that track finds no node and loads it again from disk ("reloads" +
//   the reload's time in hook.log).
//   Not exact (behind its switch): sounds sound the same, but a reload costs a disk read + decode on the client thread.
// sound_cache_idle_min=<minutes> (1..1440, default 10): how long a sound must be unused before it can be evicted.
#pragma once
#include <cstdint>
#include <cstddef>
#include <vector>
#include <algorithm>

namespace sndc {
// _Hash object (AM+0x08): max_load_factor float +0, list head node* +8, size +0x10, bucket vector begin +0x18 / end +0x20
// (2 node* per bucket: first, last; an empty bucket = head, head), mask +0x30, bucket count +0x38
static const size_t kHashMaxLoad = 0x00, kHashHead = 0x08, kHashSize = 0x10, kHashVec = 0x18, kHashVecEnd = 0x20, kHashMask = 0x30,
                    kHashBuckets = 0x38;
// list node (0x38): next +0, prev +8, key std::string +0x10, value (sf::SoundBuffer*) +0x30
static const size_t kNodeNext = 0x00, kNodePrev = 0x08, kNodeKey = 0x10, kNodeVal = 0x30, kNodeBytes = 0x38;
// MSVC 2015 std::string (0x20): inline buffer / pointer +0, size +0x10, capacity +0x18 (> 15 = on the heap)
static const size_t kStrSize = 0x10, kStrCap = 0x18, kMaxKey = 4096;
// sf::SoundBuffer (0x38): m_buffer ALuint +0, m_samples vector<Int16> begin +0x08 / end +0x10 / capacity +0x18,
// m_duration +0x20, m_sounds std::set<Sound*> head +0x28 / SIZE +0x30
static const size_t kSbBegin = 0x08, kSbEnd = 0x10, kSbCap = 0x18, kSbSoundsSize = 0x30, kSbBytes = 0x38;

template <class T> inline T rd(uintptr_t a) { return *(const T*)a; }

inline uint64_t fnv1a(const char* p, size_t n) {           // std::hash<std::string> of this MSVC (0x1807D86B0)
    uint64_t h = 0xCBF29CE484222325ull;
    for (size_t i = 0; i < n; i++) { h ^= (uint8_t)p[i]; h *= 0x100000001B3ull; }
    return h;
}
inline bool str_view(uintptr_t s, const char** p, size_t* n) {   // false: does not look like a std::string
    const size_t size = rd<size_t>(s + kStrSize), cap = rd<size_t>(s + kStrCap);
    if (cap < 15 || size > cap || size > kMaxKey) return false;
    *p = cap > 15 ? rd<const char*>(s) : (const char*)s; *n = size;
    return *p != nullptr;
}
inline bool key_hash(uintptr_t s, uint64_t* h) { const char* p; size_t n; if (!str_view(s, &p, &n)) return false; *h = fnv1a(p, n); return true; }

// The bucket table looks like the engine's: buckets a power of two >= 8, mask = buckets - 1, 16 bytes per bucket
inline bool layout_ok(uintptr_t h) {
    const uint64_t mask = rd<uint64_t>(h + kHashMask), nb = rd<uint64_t>(h + kHashBuckets);
    const uintptr_t head = rd<uintptr_t>(h + kHashHead), vb = rd<uintptr_t>(h + kHashVec), ve = rd<uintptr_t>(h + kHashVecEnd);
    if (!head || !vb || nb < 8 || (nb & (nb - 1)) || mask != nb - 1 || ve < vb || ve - vb != nb * 16) return false;
    const float ml = rd<float>(h + kHashMaxLoad);
    return ml > 0.0f && ml <= 16.0f && rd<uint64_t>(h + kHashSize) < (1ull << 24);
}

struct Entry { uintptr_t node, buf; uint64_t hash, bytes; bool pinned; };
// Every node of the list (exactly `size` of them, prev links consistent, back to the head). NULL values (failed loads)
// are counted in *nulls, the rest written to out. < 0: the list does not match the map (then nothing may be changed).
inline int64_t walk(uintptr_t h, Entry* out, size_t max, uint64_t* nulls) {
    const uintptr_t head = rd<uintptr_t>(h + kHashHead);
    const uint64_t size = rd<uint64_t>(h + kHashSize);
    uint64_t seen = 0; int64_t n = 0; *nulls = 0;
    uintptr_t prev = head;
    for (uintptr_t nd = rd<uintptr_t>(head + kNodeNext); nd != head; prev = nd, nd = rd<uintptr_t>(nd + kNodeNext)) {
        if (!nd || ++seen > size) return -1;                          // a broken link, or longer than the map's size
        if (rd<uintptr_t>(nd + kNodePrev) != prev) return -2;
        uint64_t kh; if (!key_hash(nd + kNodeKey, &kh)) return -3;
        const uintptr_t buf = rd<uintptr_t>(nd + kNodeVal);
        if (!buf) { (*nulls)++; continue; }
        const uintptr_t b = rd<uintptr_t>(buf + kSbBegin), e = rd<uintptr_t>(buf + kSbEnd), c = rd<uintptr_t>(buf + kSbCap);
        if (e < b || c < e || ((e - b) & 1) || (!b && e)) return -4;   // not a vector<Int16>
        if ((size_t)n >= max) return -5;
        out[n++] = Entry{ nd, buf, kh, 2 * (uint64_t)(e - b) /* 4 bytes per sample */, rd<uint64_t>(buf + kSbSoundsSize) != 0 };
    }
    if (seen != size || rd<uintptr_t>(head + kNodePrev) != prev) return -6;
    return n;
}
// The node lies in its key's bucket range [first, last] (what the engine's erase fixes up). Checked before every erase.
inline bool in_bucket(uintptr_t h, uintptr_t node) {
    uint64_t kh; if (!key_hash(node + kNodeKey, &kh)) return false;
    const uintptr_t head = rd<uintptr_t>(h + kHashHead);
    const uintptr_t* v = (const uintptr_t*)(rd<uintptr_t>(h + kHashVec) + (kh & rd<uint64_t>(h + kHashMask)) * 16);
    const uintptr_t lo = v[0], hi = v[1];
    if (lo == head || hi == head) return false;
    const uint64_t size = rd<uint64_t>(h + kHashSize);
    uintptr_t x = lo;
    for (uint64_t i = 0; i <= size && x && x != head; i++) {
        if (x == node) return true;
        if (x == hi) return false;
        x = rd<uintptr_t>(x + kNodeNext);
    }
    return false;
}

// LRU choice. Candidates: no sound attached (pinned = false), some bytes, unused for >= idleMs (lastMs = the last acquire,
// or the hook's start for a sound not acquired since). Only while total > cap: the oldest go first until total <= 90 % of
// the cap (or maxVictims, or no candidate left: reached = false).
struct Item { uint64_t bytes; double lastMs; bool pinned; };
struct Choice { std::vector<size_t> victims; uint64_t candidates = 0, candBytes = 0, pinned = 0, pinnedBytes = 0, freed = 0, after = 0, target = 0; bool reached = true; };
inline Choice choose(const std::vector<Item>& items, uint64_t total, uint64_t capBytes, double nowMs, double idleMs, size_t maxVictims) {
    Choice c; c.after = total; c.target = capBytes - capBytes / 10;
    std::vector<size_t> cand;
    for (size_t i = 0; i < items.size(); i++) {
        const Item& it = items[i];
        if (it.pinned) { c.pinned++; c.pinnedBytes += it.bytes; continue; }
        if (!it.bytes || nowMs - it.lastMs < idleMs) continue;
        cand.push_back(i); c.candidates++; c.candBytes += it.bytes;
    }
    if (total <= capBytes) return c;
    std::stable_sort(cand.begin(), cand.end(), [&](size_t a, size_t b) { return items[a].lastMs < items[b].lastMs; });
    for (size_t i : cand) {
        if (c.after <= c.target || c.victims.size() >= maxVictims) break;
        c.victims.push_back(i); c.freed += items[i].bytes; c.after -= items[i].bytes;
    }
    c.reached = c.after <= c.target;
    return c;
}

// One eviction, the engine's order: value cleared, ~SoundBuffer, operator delete, then the node erased (key + node freed).
// 0 = done; 1..3 = refused, nothing changed (value no longer this buffer / a sound attached now / not in its bucket).
template <class DtorFn, class DeleteFn, class EraseFn>
inline int evict_one(uintptr_t h, uintptr_t node, uintptr_t buf, DtorFn dtor, DeleteFn del, EraseFn erase) {
    if (rd<uintptr_t>(node + kNodeVal) != buf) return 1;
    if (rd<uint64_t>(buf + kSbSoundsSize) != 0) return 2;
    if (!in_bucket(h, node)) return 3;
    *(uintptr_t*)(node + kNodeVal) = 0;
    dtor((void*)buf);
    del((void*)buf, kSbBytes);
    uintptr_t it = 0;
    erase(h, &it, node);
    return 0;
}
}  // namespace sndc

#ifndef SNDC_TEST
// ---- engine glue: client thread only (AcquireSound callers: radiant.play_sound 0x180204B70, the renderer's effect list
// 0x180BE3670; Update: the client main loop)
namespace sndc {
static const Site kSiteAcquire = { 0x7D4940, {0x48,0x8B,0xC4,0x48,0x89,0x50,0x10,0x48,0x89,0x48,0x08,0x55,0x56,0x57,0x41,0x54}, 7,
                                   "AudioManager::AcquireSound" };   // mov rax,rsp; mov [rax+10h],rdx
static const Site kSiteUpdate  = { 0x7D5F10, {0x48,0x89,0x5C,0x24,0x08,0x48,0x89,0x74,0x24,0x10,0x57,0x48,0x83,0xEC,0x20,0x48}, 5,
                                   "AudioManager::Update" };         // mov [rsp+8],rbx
static const uint32_t kRvaSingleton = 0x23F4DC0, kRvaGetter = 0x21F500, kGetterLoad = 0x541;   // getter+0x53E: mov rax,[rip+x]
static const uint32_t kRvaErase = 0x286AF0, kRvaOpDelete2978 = 0x2978;
static const uint32_t kAmMap = 0x08;                        // the _Hash inside the AudioManager
// _Hash<string, int>::erase(this, iterator* out, node*) 0x180286AF0, whole body (0xF1 bytes, 1.1.0.949)
static const uint8_t kEraseBody[0xF1] = {
    0x48,0x89,0x5C,0x24,0x08,0x48,0x89,0x74,0x24,0x10,0x4C,0x89,0x44,0x24,0x18,0x57,0x48,0x83,0xEC,0x20,0x4D,0x8B,0x48,0x20,
    0x49,0x8B,0xF8,0x49,0x83,0xC0,0x10,0x48,0x8B,0xF2,0x4C,0x8B,0xD1,0x49,0x83,0x78,0x18,0x10,0x72,0x03,0x4D,0x8B,0x00,0x33,
    0xC9,0x48,0xBA,0x25,0x23,0x22,0x84,0xE4,0x9C,0xF2,0xCB,0x4D,0x85,0xC9,0x74,0x24,0x49,0xBB,0xB3,0x01,0x00,0x00,0x00,0x01,
    0x00,0x00,0x66,0x0F,0x1F,0x44,0x00,0x00,0x41,0x0F,0xB6,0x04,0x08,0x48,0xFF,0xC1,0x48,0x33,0xD0,0x49,0x0F,0xAF,0xD3,0x49,
    0x3B,0xC9,0x72,0xEC,0x4D,0x8B,0x42,0x30,0x49,0x8B,0x4A,0x18,0x4C,0x23,0xC2,0x49,0xC1,0xE0,0x04,0x49,0x03,0xC8,0x48,0x39,
    0x79,0x08,0x75,0x25,0x48,0x39,0x39,0x75,0x16,0x49,0x8B,0x42,0x08,0x48,0x89,0x01,0x49,0x8B,0x4A,0x18,0x49,0x8B,0x42,0x08,
    0x4A,0x89,0x44,0x01,0x08,0xEB,0x15,0x48,0x8B,0x47,0x08,0x48,0x89,0x41,0x08,0xEB,0x0B,0x48,0x39,0x39,0x75,0x0B,0x48,0x8B,
    0x07,0x48,0x89,0x01,0x48,0x8B,0x7C,0x24,0x40,0x48,0x8B,0x47,0x08,0x48,0x8D,0x4F,0x10,0x48,0x8B,0x1F,0x48,0x89,0x18,0x48,
    0x8B,0x17,0x48,0x8B,0x47,0x08,0x48,0x89,0x42,0x08,0x49,0xFF,0x4A,0x10,0xE8,0x89,0x48,0xD8,0xFF,0x48,0x8B,0xCF,0xE8,0xAD,
    0xBD,0xD7,0xFF,0x48,0x89,0x1E,0x48,0x8B,0xC6,0x48,0x8B,0x74,0x24,0x38,0x48,0x8B,0x5C,0x24,0x30,0x48,0x83,0xC4,0x20,0x5F,
    0xC3 };   // +0xCE call 0x18000B44C (std::string dtor thunk), +0xD6 call 0x180002978 (operator delete)
static const uint8_t kOpDelete2978[5] = { 0xE9,0xDB,0x6C,0x12,0x00 };   // thunk chain -> _free_base 0x180169DD8
// sfml-audio-2.dll as shipped with 1.1.0.949 (TimeDateStamp 0x5A988367, SizeOfImage 0x13F000)
static const DWORD kSfmlStamp = 0x5A988367, kSfmlSize = 0x13F000;
static const uint8_t kSbDtorHead[16] = { 0x48,0x8B,0xC4,0x57,0x41,0x56,0x41,0x57,0x48,0x83,0xEC,0x40,0x48,0xC7,0x40,0xC8 };
static const uint8_t kSbSampleCount[12] = { 0x48,0x8B,0x41,0x10,0x48,0x2B,0x41,0x08,0x48,0xD1,0xF8,0xC3 };   // (end - begin) / 2 at +0x10 / +0x08
static const uint8_t kSbAttach[24] = { 0x48,0x89,0x54,0x24,0x10,0x48,0x83,0xEC,0x48,0x0F,0xB6,0x44,0x24,0x50,0x4C,0x8D,0x4C,0x24,0x58,
                                       0x48,0x83,0xC1,0x28,0x88 };                                     // m_sounds.insert at +0x28
static const uint8_t kSbCtor[0x50] = {   // SoundBuffer(): m_buffer +0, samples +8..+0x18, m_duration +0x20, m_sounds +0x28 (head, size)
    0x48,0x89,0x4C,0x24,0x08,0x57,0x48,0x83,0xEC,0x30,0x48,0xC7,0x44,0x24,0x20,0xFE,0xFF,0xFF,0xFF,0x48,0x89,0x5C,0x24,0x50,
    0x48,0x89,0x74,0x24,0x58,0x48,0x8B,0xF9,0xE8,0x9B,0xE1,0xFF,0xFF,0x90,0x33,0xF6,0x89,0x37,0x48,0x89,0x77,0x08,0x48,0x89,
    0x77,0x10,0x48,0x89,0x77,0x18,0x48,0x8D,0x4F,0x20,0xFF,0x15,0xD8,0x39,0x07,0x00,0x48,0x8D,0x5F,0x28,0x48,0x89,0x5C,0x24,
    0x48,0x48,0x89,0x33,0x48,0x89,0x73,0x08 };

typedef void* (*acquire_t)(uintptr_t am, void* out, const uint8_t* track, int maxInst);
typedef void (*update_t)(uintptr_t am);
typedef void (*sb_dtor_t)(void* self);
typedef void (*op_del_t)(void* p, size_t n);
typedef uintptr_t* (*erase_t)(uintptr_t hash, uintptr_t* out, uintptr_t node);
static acquire_t g_acqOrig; static update_t g_updOrig;
static sb_dtor_t g_sbDtor; static op_del_t g_opDel; static erase_t g_erase;
static uintptr_t* g_singleton;
static SRWLOCK g_lock = SRWLOCK_INIT;                         // our tables (the engine map itself is client-thread only)
static std::unordered_map<uint64_t, double>* g_last;          // FNV-1a(track) -> last AcquireSound, ms since start
static std::unordered_set<uint64_t>* g_evicted;               // tracks we evicted and that were not reloaded since
static double g_installMs, g_lastPass;
static DWORD g_tid;                                          // the client thread (first Update)
static volatile LONG64 g_acquires, g_offThread, g_reloads;
static volatile LONG g_blocked;                              // 1: no more evictions this session (logged once)
static double g_reloadMsSum, g_reloadMsMax;
static uint64_t g_evictedAll, g_evictedAllBytes;
static unsigned g_passes;

static void* hk_acquire(uintptr_t am, void* out, const uint8_t* track, int maxInst) {
    const uintptr_t self = *g_singleton;
    if (am != self || !self) return g_acqOrig(am, out, track, maxInst);
    InterlockedIncrement64(&g_acquires);
    if (g_tid && GetCurrentThreadId() != g_tid) InterlockedIncrement64(&g_offThread);
    uint64_t kh = 0; const bool keyOk = key_hash((uintptr_t)track, &kh);
    bool wasEvicted = false;
    if (keyOk) {
        AcquireSRWLockExclusive(&g_lock);
        (*g_last)[kh] = ms_since_start();
        wasEvicted = !g_evicted->empty() && g_evicted->count(kh) != 0;
        ReleaseSRWLockExclusive(&g_lock);
    }
    if (!wasEvicted) return g_acqOrig(am, out, track, maxInst);
    const uint64_t sizeBefore = rd<uint64_t>(am + kAmMap + kHashSize);
    LARGE_INTEGER a, b; QueryPerformanceCounter(&a);
    void* r = g_acqOrig(am, out, track, maxInst);
    QueryPerformanceCounter(&b);
    if (rd<uint64_t>(am + kAmMap + kHashSize) == sizeBefore + 1) {   // a node was made again: read from disk (or the load failed)
        const double ms = ticks_to_ms(b.QuadPart - a.QuadPart);
        AcquireSRWLockExclusive(&g_lock);
        g_evicted->erase(kh);
        g_reloadMsSum += ms; if (ms > g_reloadMsMax) g_reloadMsMax = ms;
        ReleaseSRWLockExclusive(&g_lock);
        InterlockedIncrement64(&g_reloads);
    }   // else: "ran out of sounds" / per-name cap returned before the map; the next acquire reloads it
    return r;
}

static int64_t walk_seh(uintptr_t h, Entry* out, size_t max, uint64_t* nulls) {
    __try { if (!layout_ok(h)) return -10; return walk(h, out, max, nulls); }
    __except (EXCEPTION_EXECUTE_HANDLER) { return -11; }
}
static int evict_seh(uintptr_t h, uintptr_t node, uintptr_t buf) {
    __try { return evict_one(h, node, buf, g_sbDtor, g_opDel, g_erase); }
    __except (EXCEPTION_EXECUTE_HANDLER) { return -1; }
}

static void block(const char* why, long long a = 0) {
    if (InterlockedExchange(&g_blocked, 1) == 0) logf("sound cache cap: evictions OFF for this session: %s (%lld)", why, a);
}

static void pass(uintptr_t am) {                              // client thread, before the engine's Update
    LARGE_INTEGER t0, t1; QueryPerformanceCounter(&t0);
    const double now = ms_since_start();
    const uintptr_t h = am + kAmMap;
    static std::vector<Entry> ents;
    const uint64_t size = rd<uint64_t>(h + kHashSize);
    if (size < (1ull << 20) && ents.size() < size + 16) ents.resize((size_t)size + 256);
    uint64_t nulls = 0;
    const int64_t n = walk_seh(h, ents.data(), ents.size(), &nulls);
    if (n < 0) { block("the sound map does not look like the engine's (walk)", n); return; }
    if (InterlockedCompareExchange64(&g_offThread, 0, 0) != 0) block("AcquireSound was called off the client thread", (long long)g_offThread);
    uint64_t total = 0;
    std::vector<Item> items((size_t)n);
    AcquireSRWLockShared(&g_lock);
    for (int64_t i = 0; i < n; i++) {
        total += ents[(size_t)i].bytes;
        auto it = g_last->find(ents[(size_t)i].hash);
        items[(size_t)i] = Item{ ents[(size_t)i].bytes, it != g_last->end() ? it->second : g_installMs, ents[(size_t)i].pinned };
    }
    ReleaseSRWLockShared(&g_lock);
    const uint64_t cap = (uint64_t)g_feat.soundCacheCapMb << 20;
    const Choice c = choose(items, total, cap, now, 60000.0 * g_feat.soundCacheIdleMin, 256);
    size_t done = 0; uint64_t freed = 0; int refused = 0, fault = 0;
    std::vector<uint64_t> gone;
    if (!c.victims.empty() && !g_blocked) {
        for (size_t vi : c.victims) {
            const Entry& e = ents[vi];
            const int r = evict_seh(h, e.node, e.buf);
            if (r == 0) { done++; freed += e.bytes; gone.push_back(e.hash); }
            else if (r < 0) { fault++; break; }
            else refused++;
        }
        if (fault) block("an access fault during an eviction");
        if (refused) block("an eviction was refused (node / buffer / bucket check)", refused);
    }
    if (!gone.empty()) {
        AcquireSRWLockExclusive(&g_lock);
        for (uint64_t kh : gone) g_evicted->insert(kh);
        ReleaseSRWLockExclusive(&g_lock);
    }
    g_evictedAll += done; g_evictedAllBytes += freed; g_passes++;
    QueryPerformanceCounter(&t1);
    if (!done && (g_passes & 1)) return;                       // a line per minute, and every pass that evicts
    const double MB = 1.0 / 1048576.0;
    const long long rel = (long long)g_reloads;
    const char* note = total <= cap ? "" : g_blocked ? ", evictions OFF" : c.reached ? "" :
                       c.victims.size() >= 256 ? ", 256 per pass: more in the next pass" : ", not reached: the rest is in use or used recently";
    logf("sound cache: %lld entries (+%llu NULL), %.1f MB (4 B/sample), pinned %llu (%.1f MB), idle >= %d min %llu (%.1f MB); "
         "evicted this pass %zu = %.1f MB -> %.1f MB (cap %d MB, target %.1f MB%s), in all %llu = %.1f MB; acquires %lld; reloads %lld "
         "(ms max %.1f / avg %.2f); pass %.2f ms",
         (long long)n, (unsigned long long)nulls, total * MB, (unsigned long long)c.pinned, c.pinnedBytes * MB, g_feat.soundCacheIdleMin,
         (unsigned long long)c.candidates, c.candBytes * MB, done, freed * MB, (total - freed) * MB, g_feat.soundCacheCapMb, c.target * MB,
         note, (unsigned long long)g_evictedAll, g_evictedAllBytes * MB, (long long)g_acquires, rel, g_reloadMsMax, rel ? g_reloadMsSum / rel : 0.0,
         ticks_to_ms(t1.QuadPart - t0.QuadPart));
}

static void hk_update(uintptr_t am) {
    if (am && am == *g_singleton) {
        if (!g_tid) g_tid = GetCurrentThreadId();
        const double now = ms_since_start();
        if (g_lastPass == 0) g_lastPass = now;
        else if (now - g_lastPass >= 30000.0 && GetCurrentThreadId() == g_tid) { g_lastPass = now; pass(am); }
    }
    g_updOrig(am);
}

static bool install(uint8_t* eng) {
    const char* bad = nullptr;
    const uint8_t* ld = eng + kRvaGetter + kGetterLoad;
    HMODULE sf = GetModuleHandleW(L"sfml-audio-2.dll");
    const uint8_t* sfb = (const uint8_t*)sf;
    const IMAGE_NT_HEADERS64* nt = sf ? (const IMAGE_NT_HEADERS64*)(sfb + ((const IMAGE_DOS_HEADER*)sfb)->e_lfanew) : nullptr;
    const uint8_t* dtor = sf ? (const uint8_t*)GetProcAddress(sf, "??1SoundBuffer@sf@@QEAA@XZ") : nullptr;
    const uint8_t* ctor = sf ? (const uint8_t*)GetProcAddress(sf, "??0SoundBuffer@sf@@QEAA@XZ") : nullptr;
    const uint8_t* cnt = sf ? (const uint8_t*)GetProcAddress(sf, "?getSampleCount@SoundBuffer@sf@@QEBA_KXZ") : nullptr;
    const uint8_t* att = sf ? (const uint8_t*)GetProcAddress(sf, "?attachSound@SoundBuffer@sf@@AEBAXPEAVSound@2@@Z") : nullptr;
    if (memcmp(eng + kRvaErase, kEraseBody, sizeof(kEraseBody)) != 0) bad = "_Hash::erase 0x286AF0";
    else if (memcmp(eng + kRvaOpDelete2978, kOpDelete2978, sizeof(kOpDelete2978)) != 0) bad = "operator delete thunk 0x2978";
    else if (ld[-3] != 0x48 || ld[-2] != 0x8B || ld[-1] != 0x05 || ld + 4 + *(const int32_t*)ld != eng + kRvaSingleton) bad = "AudioManager singleton load in 0x21F500";
    else if (!sf || !nt || nt->FileHeader.TimeDateStamp != kSfmlStamp || nt->OptionalHeader.SizeOfImage != kSfmlSize) bad = "sfml-audio-2.dll (build)";
    else if (!dtor || memcmp(dtor, kSbDtorHead, sizeof(kSbDtorHead)) != 0) bad = "sf::SoundBuffer::~SoundBuffer";
    else if (!ctor || memcmp(ctor, kSbCtor, sizeof(kSbCtor)) != 0) bad = "sf::SoundBuffer::SoundBuffer (layout)";
    else if (!cnt || memcmp(cnt, kSbSampleCount, sizeof(kSbSampleCount)) != 0) bad = "sf::SoundBuffer::getSampleCount";
    else if (!att || memcmp(att, kSbAttach, sizeof(kSbAttach)) != 0) bad = "sf::SoundBuffer::attachSound";
    if (bad) { logf("REFUSED sound cache cap: %s differs from the 1.1.0.949 build", bad); return false; }
    g_last = new (std::nothrow) std::unordered_map<uint64_t, double>();
    g_evicted = new (std::nothrow) std::unordered_set<uint64_t>();
    if (!g_last || !g_evicted) return false;
    g_singleton = (uintptr_t*)(eng + kRvaSingleton);
    g_sbDtor = (sb_dtor_t)dtor; g_opDel = (op_del_t)(eng + kRvaOpDelete2978); g_erase = (erase_t)(eng + kRvaErase);
    g_installMs = ms_since_start();
    // the last-use stamps first: without them every sound would look idle since the start
    install_hook(eng + kSiteAcquire.rva, kSiteAcquire.expect, kSiteAcquire.stolen, (void*)hk_acquire, kSiteAcquire.name, (void**)&g_acqOrig);
    if (!g_acqOrig) return false;
    install_hook(eng + kSiteUpdate.rva, kSiteUpdate.expect, kSiteUpdate.stolen, (void*)hk_update, kSiteUpdate.name, (void**)&g_updOrig);
    return g_updOrig != nullptr;
}
}  // namespace sndc
#endif
