// engine_survey_core.h - the engine-independent logic of the decompile-survey items (docs\decompile_survey.md, 2026-11-20;
// branch engine-survey). Shared by engine_survey.h (in the hook, on engine memory) and native\test\engine_survey_test.cpp
// (fake allocator pools, a fake intern table, real C++ throws). No Windows or engine headers here except <intrin.h>.
//
//   #1 calloc_fast  CachingAllocator small-pool pop (0x1550540) without the engine's stack frame, plus a prefetch of the
//                   block the NEXT pop of that size will return (one ahead). Same loads / stores to the pool, same order.
//   #3 sstr_memo    per-thread memo in front of the StaticString intern 0x2D12F0 (TBB spin lock + djb2 + 64-bit modulo +
//                   chain strcmp, every call). Interned strings are never freed or changed and the table only grows, so the
//                   same characters always give the same pointer.
//   D1 exc_census   _CxxThrowException type name from the ThrowInfo (x64: RVAs from the throwing module's image base).
//   #4 tex_reload   names freed by releaseUnusedResources that come back through addResource (count only).
#pragma once
#include <stdint.h>
#include <string.h>
#include <intrin.h>
#include <xmmintrin.h>   // _mm_prefetch
#include <string>
#include <unordered_map>

// ---- #1 CachingAllocator::Allocate small path (0x1551A80 -> jb thunk 0x7F6D -> 0x1550540), engine bytes at 0x155081E:
//      mov rax,[rsi+38h] ; mov rdx,[rax+rdi*8] ; mov rcx,[rdx] ; test rcx,rcx ; je refill ; mov rax,[rcx] ; mov [rdx],rax
//      refill: mov rcx,rdx ; call 0x83A55 (thunk -> 0x62FDA0, boost pool malloc_need_resize: new chunk, returns its first block)
//      self+0x38 = boost::pool* per exact size (n < 0x200); pool+0 = free-list head, block+0 = next free block.
typedef void* (*cpf_refill_t)(void* pool);
static inline void* cpf_pop(const uint8_t* self, uint64_t n, cpf_refill_t refill) {
    void** pool = *(void** const*)(*(const uint8_t* const*)(self + 0x38) + n * 8);
    void* p = *pool;
    if (!p) return refill(pool);                       // empty: the engine's own refill (same call, same argument)
    void* nx = *(void* const*)p;
    *pool = nx;
    _mm_prefetch((const char*)nx, _MM_HINT_T0);        // the next pop's block; nx may be 0 (a prefetch never faults)
    return p;
}
// verify (1 call in 4096): run the engine's pop instead and check it did what cpf_pop assumes
// 0 = consistent (popped the old head, new head = *p), 1 = refill (head was empty: nothing to compare), 2 = MISMATCH
static inline int cpf_check(void* h0, void* p, void* headAfter) {
    if (!h0) return 1;
    return (p == h0 && headAfter == *(void* const*)p) ? 0 : 2;
}

// ---- #3 StaticString intern memo. Entry = 64 bytes, direct-mapped by the INPUT pointer; a hit needs the same characters
//      (compared through the terminator, never read past it), or the input pointer is the interned pointer itself (the hot
//      callers 4B6040 / 4B60C0 intern, then intern the result again: that second call is a pointer compare).
static const uint32_t SS_SLOTS = 256, SS_MAXLEN = 43;   // strings longer than 43 bytes go to the engine every time
struct SsEnt { const char* src; const char* res; uint32_t len; char s[SS_MAXLEN + 1]; };
static_assert(sizeof(SsEnt) == 64, "SsEnt is one cache line");
struct SsTab {
    SsEnt e[SS_SLOTS];
    uint64_t hits, ptrHits, misses, longs, verified, verifyNext;   // this thread's counters (read racily by the logger)
};
static inline uint32_t ss_slot(const char* s) { uintptr_t a = (uintptr_t)s; return (uint32_t)((a >> 3) ^ (a >> 11)) & (SS_SLOTS - 1); }
// the memo's answer for s, or nullptr (miss)
static inline const char* ss_find(SsTab* t, const char* s) {
    SsEnt& e = t->e[ss_slot(s)];
    if (e.src != s || !e.res) return nullptr;
    if (s == e.res) { t->ptrHits++; return e.res; }    // an interned pointer: its characters are the entry's, forever
    const uint32_t n = e.len;
    for (uint32_t i = 0; i < n; i++) if (s[i] != e.s[i]) return nullptr;   // stops at s's terminator (e.s has none before n)
    return s[n] == 0 ? e.res : nullptr;
}
// after an engine call: remember (s -> res) if s is short enough; false = too long (not stored)
static inline bool ss_store(SsTab* t, const char* s, const char* res) {
    uint32_t n = 0;
    while (n <= SS_MAXLEN && s[n]) n++;
    if (n > SS_MAXLEN) return false;
    SsEnt& e = t->e[ss_slot(s)];
    e.src = s; e.res = res; e.len = n;
    memcpy(e.s, s, n); e.s[n] = 0;
    return true;
}

// ---- D1: the thrown type from _CxxThrowException's ThrowInfo (MSVC x64 ehdata: every field an image-relative offset)
//      ThrowInfo { u32 attributes; i32 pmfnUnwind; i32 pForwardCompat; i32 pCatchableTypeArray }
//      CatchableTypeArray { i32 n; i32 types[n] }   CatchableType { u32 properties; i32 pType; ... }
//      TypeDescriptor { void* vftable; void* spare; char name[] }   -> name of types[0] = the most derived type
// Caller guards with SEH (bad memory = no name). out gets e.g. ".?AVbad_alloc@std@@".
static inline void exc_type_name_raw(const uint8_t* ti, const uint8_t* base, char* out, size_t outLen) {
    out[0] = 0;
    if (!ti) { strncpy_s(out, outLen, "(rethrow)", _TRUNCATE); return; }
    if (!base) { strncpy_s(out, outLen, "(no module)", _TRUNCATE); return; }
    const int32_t cta = *(const int32_t*)(ti + 0xC);
    if (!cta || *(const int32_t*)(base + cta) <= 0) { strncpy_s(out, outLen, "(no types)", _TRUNCATE); return; }
    const int32_t ct = *(const int32_t*)(base + cta + 4);
    const int32_t td = *(const int32_t*)(base + ct + 4);
    const char* nm = (const char*)(base + td + 0x10);
    size_t i = 0; for (; i + 1 < outLen && nm[i] && i < 200; i++) out[i] = nm[i];
    out[i] = 0;
}

// ---- #4 texture re-reads: names releaseUnusedResources frees (its name-map erase 0x123D650) that addResource 0x123C3F0
//      asks for again. A freed name is "pending" until the next add of the same (type, name); that add creates a new
//      resource (the freed one left the name map), which the engine then loads again from the .smod. Count only.
static inline uint64_t tex_fnv(int type, const char* s, size_t n) {
    uint64_t h = 0xCBF29CE484222325ull ^ (uint32_t)type;
    for (size_t i = 0; i < n; i++) { h ^= (uint8_t)s[i]; h *= 0x100000001B3ull; }
    return h;
}
static const int TEX_BINS = 7;                          // time from free to re-add: < 0.1 s, < 1 s, < 5 s, < 30 s, < 2 min, < 10 min, more
static const double kTexBinS[TEX_BINS - 1] = { 0.1, 1, 5, 30, 120, 600 };
static inline int tex_bin(double s) { int b = 0; while (b < TEX_BINS - 1 && s >= kTexBinS[b]) b++; return b; }
struct TexName { std::string name; int type = 0; bool pending = false; double freedAt = 0; uint64_t frees = 0, readds = 0; };
struct TexType { uint64_t frees = 0, readds = 0, bins[TEX_BINS] = {}; };
struct TexProbe {
    std::unordered_map<uint64_t, TexName> names;        // (type, name) hash -> state
    std::unordered_map<int, TexType> types;
    uint64_t dropped = 0, collisions = 0;
    size_t maxNames = 20000;                            // memory bound: later new names are counted as dropped
    void on_free(int type, const char* s, size_t n, double nowS) {
        types[type].frees++;
        const uint64_t h = tex_fnv(type, s, n);
        auto it = names.find(h);
        if (it == names.end()) {
            if (names.size() >= maxNames) { dropped++; return; }
            TexName& t = names[h]; t.name.assign(s, n > 160 ? 160 : n); t.type = type;
            it = names.find(h);
        } else if (it->second.type != type || it->second.name.compare(0, std::string::npos, s, n > 160 ? 160 : n) != 0) { collisions++; return; }
        it->second.pending = true; it->second.freedAt = nowS; it->second.frees++;
    }
    // true = this add brings back a name freed earlier (the engine creates and loads it again). The caller counts every add
    // itself (the hook only calls this when its bitmap says the name may be pending).
    bool on_add(int type, const char* s, size_t n, double nowS) {
        auto it = names.find(tex_fnv(type, s, n));
        if (it == names.end() || !it->second.pending) return false;
        if (it->second.type != type || it->second.name.compare(0, std::string::npos, s, n > 160 ? 160 : n) != 0) { collisions++; return false; }
        it->second.pending = false; it->second.readds++;
        TexType& ty = types[type];
        ty.readds++; ty.bins[tex_bin(nowS - it->second.freedAt)]++;
        return true;
    }
};
