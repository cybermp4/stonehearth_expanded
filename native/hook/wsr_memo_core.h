// wsr_memo_core.h - the logic of wsr_memo (wsr_memo.h), shared with the offline test native\test\wsr_memo_test.cpp.
// Memo in front of FUN_180696C70 (entity region -> world space): out = in rotated by the entity's facing (rounded to 90
// degrees) and translated by its world position (rounded to int, minus the rotated model origin). The engine rebuilds
// (allocates) the result on every call. Decompile of 0x696C70 (engine 1.1.0.949):
//   GetMobCached(entity) -> mob; no mob: out = copy of in.
//   ACAC50(mob, xf, parentSp): world transform, recursing over the parent chain (parent = weak_ptr at mob+0x190, local
//     position mob+0x1F8, orientation quaternion mob+0x210); 696C70 reads only its position (xf+0) and quaternion (xf+0x18).
//   model origin mob+0x1C0..0x1D7 (3 doubles), rotated by the quaternion and subtracted when not zero.
//   rotated / translated copy the input's header (churn, tag) and cubes; translate() only adds the offset (no globals).
// So the result is a pure function of (input header + cubes, xf[0..0x38), origin). A hit needs all three byte-equal; the
// slot is picked by (entity, input pointer) only to keep unrelated calls apart. No invalidation events are needed: any
// change to any input shows up in the bytes compared on every call.
// Region<double,3> layout: +0 churn u32, +4 tag u32, +8 vector<Cube<double,3>> (begin, end, cap; 0x38 bytes a cube),
// +0x20 not used by these paths, +0x28 read-only flag (the copy constructor 0x2EC220 and translated both write 0).
// Cube<double,3>: min (3 doubles) +0, max +0x18, tag (int) +0x30; +0x34..0x37 is PADDING. The rotate helpers
// (0x698620 / 0x6987C0 / 0x698960) build each output cube in a stack buffer from min, max and tag, then copy all 0x38
// bytes (add_unique_cube), so a rotated answer's padding is stack garbage that differs from call to call. Every compare
// here is therefore field-wise (the first 0x34 bytes of each cube). The first in-game verify (20261123_035950, byte-wise
// compare) counted 4,384 "mismatches" in 30.66 M compared hits; docs\wsr_memo.md.
#pragma once
#include <stdint.h>
#include <string.h>
#include <atomic>

// Sizes: the 256 B - 1 KB blocks 0x696C70 allocated (memory_section.md) are 5-18 cubes; 64 covers them. A slot's Regions
// keep the largest capacity they ever held (operator= reuses it; engine-allocated vectors are never freed from here), so
// the RAM is bounded by WSR_BUDGET: past it, misses are no longer stored (counted as passBudget).
static const uint32_t WSR_SLOTS = 16384, WSR_MAXCUBES = 64, WSR_XF = 0x38, WSR_ORIGIN = 0x18;
static const uint64_t WSR_BUDGET = 64ull << 20;            // cube-vector capacity held in slots, bytes
static const uint32_t WSR_MOB_ORIGIN = 0x1C0;              // mob+0x1C0: model origin (3 doubles), read by 0x696C70
static const uint32_t WSR_CUBE = 0x38, WSR_CUBE_DATA = 0x34; // a cube's size and its data bytes (min, max, tag; then padding)
static const uint32_t WSR_MISREC = 4;                      // verify: the first mismatches kept in detail for the log

struct WsrApi {                                            // engine functions (or the test's fakes)
    void* (*getmob)(void* entity, uint64_t* outSp);       // Entity::GetMobCached 0x6262C0: outSp = shared_ptr<Mob> {ptr, ctrl}
    void* (*worldxf)(void* mob, uint8_t* outXf, uint64_t* outParentSp);   // 0xACAC50: world transform (0x50 bytes)
    void* (*regcopy)(void* out, const void* src);         // Region copy constructor 0x2EC220
    void* (*regassign)(void* dst, const void* src);       // Region operator= 0xBA4D50
    void (*release)(uint64_t ctrl);                       // shared_ptr control block release (uses, then weaks)
    uint64_t (*orig)(uint64_t out, uint64_t in, uint64_t spp, uint64_t d);   // the original 0x696C70 (consumes *spp)
    void (*wrelease)(uint64_t ctrl);                      // weak_ptr release (weaks only): 0xACAC50's parent out-parameter
};                                                         // is a weak_ptr<Entity> (0x696C70 drops it with +0xC only)

struct WsrSlot {
    uint8_t in[0x30];                                      // engine-owned Region copies (zero = an empty, valid Region)
    uint8_t out[0x30];
    uint64_t ent, inptr;
    uint8_t xf[WSR_XF], origin[WSR_ORIGIN];
    uint32_t ncubes;
    bool used;
    uint64_t capBytes;                                     // capacity of in + out vectors (stays after the slot is reused)
};

struct WsrMisRec {                                         // one verify mismatch (field-wise), for the log
    uint64_t ent;
    uint32_t hdrOld[2], hdrNew[2], nOld, nNew, idx;        // idx: first differing cube, ~0u when the header / count / flag differ
    uint8_t flagNew;
    uint8_t cubeOld[WSR_CUBE], cubeNew[WSR_CUBE];
    uint8_t xf[WSR_XF], origin[WSR_ORIGIN];
};
struct WsrStats {
    uint64_t calls, hits, verified, mismatch, stored;
    uint64_t padOnly;                                      // verify: the bytes differ, but only in cube padding (not a mismatch)
    uint32_t nrec; WsrMisRec rec[WSR_MISREC];              // the first mismatches
    uint64_t noEntry, otherKey, regionChanged, xfChanged, originChanged;   // misses by reason
    uint64_t passNoEnt, passEmpty, passBig, passNoMob;     // calls that go straight to the engine
    uint64_t passBudget;                                   // misses not stored: the capacity budget is used up
    uint64_t cubesStored;                                  // cubes held in used slots now (in + out)
    uint64_t capBytes;                                     // vector capacity held by all slots (the memo's heap RAM)
    uint64_t slotsUsed;
};
static inline uint64_t wsr_cap(const uint8_t* rg) {
    const uint8_t* b = *(const uint8_t* const*)(rg + 8); const uint8_t* c = *(const uint8_t* const*)(rg + 0x18);
    return b && c > b ? (uint64_t)(c - b) : 0;
}

static inline uint32_t wsr_ncubes(const uint8_t* rg) {
    const uint8_t* b = *(const uint8_t* const*)(rg + 8); const uint8_t* e = *(const uint8_t* const*)(rg + 0x10);
    return b && e > b ? (uint32_t)((e - b) / 0x38) : 0;
}
static inline uint32_t wsr_first_diff(const uint8_t* ab, const uint8_t* bb, uint32_t n) {   // field-wise; n if equal
    for (uint32_t i = 0; i < n; i++) if (memcmp(ab + (size_t)i * WSR_CUBE, bb + (size_t)i * WSR_CUBE, WSR_CUBE_DATA) != 0) return i;
    return n;
}
static inline bool wsr_region_eq(const uint8_t* a, const uint8_t* b, uint32_t n) {   // header (churn, tag) + cubes, field-wise
    if (*(const uint64_t*)a != *(const uint64_t*)b) return false;
    const uint8_t* ab = *(const uint8_t* const*)(a + 8); const uint8_t* ae = *(const uint8_t* const*)(a + 0x10);
    const uint8_t* bb = *(const uint8_t* const*)(b + 8); const uint8_t* be = *(const uint8_t* const*)(b + 0x10);
    if (ae - ab != (ptrdiff_t)n * WSR_CUBE || be - bb != (ptrdiff_t)n * WSR_CUBE) return false;
    return n == 0 || wsr_first_diff(ab, bb, n) == n;
}
static inline bool wsr_cubes_bytes_eq(const uint8_t* a, const uint8_t* b, uint32_t n) {   // all 0x38 bytes (diagnostic only)
    const uint8_t* ab = *(const uint8_t* const*)(a + 8); const uint8_t* bb = *(const uint8_t* const*)(b + 8);
    return n == 0 || memcmp(ab, bb, (size_t)n * WSR_CUBE) == 0;
}
static inline uint32_t wsr_index(uint64_t ent, uint64_t in) {
    uint64_t h = (ent >> 4) * 0x9E3779B97F4A7C15ull ^ (in >> 3) * 0xFF51AFD7ED558CCDull;
    h ^= h >> 29;
    return (uint32_t)(h >> 17) & (WSR_SLOTS - 1);
}

// One call of the hooked 0x696C70. mode 1 = serve hits from the memo, 2 = verify (run the engine on every hit, compare,
// keep the engine's result). Returns what the original returns (out).
static uint64_t wsr_call(const WsrApi& api, WsrSlot* slots, WsrStats& st, int mode, uint64_t out, uint64_t in, uint64_t spp) {
    st.calls++;
    const uint64_t ent = *(const uint64_t*)spp, entCtrl = *(const uint64_t*)(spp + 8);
    if (!ent) { st.passNoEnt++; return api.orig(out, in, spp, 0); }
    const uint8_t* rin = (const uint8_t*)in;
    const uint32_t n = wsr_ncubes(rin);
    if (n == 0) { st.passEmpty++; return api.orig(out, in, spp, 0); }
    if (n > WSR_MAXCUBES || out == in) { st.passBig++; return api.orig(out, in, spp, 0); }
    uint64_t mob[2] = { 0, 0 };
    api.getmob((void*)ent, mob);
    if (!mob[0]) { api.release(mob[1]); st.passNoMob++; return api.orig(out, in, spp, 0); }
    uint8_t xf[0x50]; memset(xf, 0, sizeof(xf));
    uint64_t parent[2] = { 0, 0 };                         // weak_ptr<Entity> {ptr, ctrl}, filled by 0xACAC50
    api.worldxf((void*)mob[0], xf, parent);
    api.wrelease(parent[1]);                               // a WEAK reference: releasing it as a shared_ptr frees entities in use
    uint8_t origin[WSR_ORIGIN]; memcpy(origin, (const uint8_t*)mob[0] + WSR_MOB_ORIGIN, WSR_ORIGIN);
    WsrSlot& s = slots[wsr_index(ent, in)];
    if (!s.used) st.noEntry++;
    else if (s.ent != ent || s.inptr != in) st.otherKey++;
    else if (s.ncubes != n || !wsr_region_eq(s.in, rin, n)) st.regionChanged++;
    else if (memcmp(s.xf, xf, WSR_XF) != 0) st.xfChanged++;
    else if (memcmp(s.origin, origin, WSR_ORIGIN) != 0) st.originChanged++;
    else {
        st.hits++;
        if (mode >= 2) {                                   // verify: the engine's answer, compared with the memo's
            const uint64_t r = api.orig(out, in, spp, 0);
            st.verified++;
            const uint8_t* ro = (const uint8_t*)out;
            const uint32_t on = wsr_ncubes(ro), sn = wsr_ncubes(s.out);
            if (on != sn || !wsr_region_eq(s.out, ro, on) || ro[0x28] != 0) {
                st.mismatch++;
                if (st.nrec < WSR_MISREC) {                // keep the first few in detail (the log prints them once)
                    WsrMisRec& m = st.rec[st.nrec];
                    memset(&m, 0, sizeof(m));
                    m.ent = ent; memcpy(m.hdrOld, s.out, 8); memcpy(m.hdrNew, ro, 8); m.nOld = sn; m.nNew = on; m.flagNew = ro[0x28];
                    m.idx = ~0u;
                    if (on == sn && *(const uint64_t*)s.out == *(const uint64_t*)ro && ro[0x28] == 0 && on) {
                        const uint8_t* sb = *(const uint8_t* const*)(s.out + 8); const uint8_t* ob = *(const uint8_t* const*)(ro + 8);
                        m.idx = wsr_first_diff(sb, ob, on);
                        if (m.idx < on) { memcpy(m.cubeOld, sb + (size_t)m.idx * WSR_CUBE, WSR_CUBE); memcpy(m.cubeNew, ob + (size_t)m.idx * WSR_CUBE, WSR_CUBE); }
                    }
                    memcpy(m.xf, xf, WSR_XF); memcpy(m.origin, origin, WSR_ORIGIN);
                    std::atomic_signal_fence(std::memory_order_release);   // the record before the count (the log thread reads it)
                    st.nrec++;
                }
                st.cubesStored -= (uint64_t)s.ncubes + sn; st.slotsUsed--;
                s.used = false;
            } else if (!wsr_cubes_bytes_eq(s.out, ro, on)) {
                st.padOnly++;                              // equal field-wise; only the padding differs (rotated answers)
            }
            api.release(mob[1]);
            return r;
        }
        api.regcopy((void*)out, s.out);                    // what 0x696C70 would have built
        api.release(mob[1]);
        api.release(entCtrl);                              // 0x696C70 takes the entity shared_ptr by value and releases it
        return out;
    }
    // miss: the engine builds the answer, the slot keeps the inputs and the answer
    const uint64_t r = api.orig(out, in, spp, 0);
    const uint32_t on = wsr_ncubes((const uint8_t*)out);
    if (s.used) { st.cubesStored -= (uint64_t)s.ncubes + wsr_ncubes(s.out); st.slotsUsed--; }
    s.used = false;
    const uint64_t need = (uint64_t)(n + on) * 0x38;       // at most this much new capacity (operator= reuses what is there)
    if (on > WSR_MAXCUBES) st.passBig++;
    else if (st.capBytes + need > WSR_BUDGET && need > s.capBytes) st.passBudget++;
    else {
        api.regassign(s.in, rin);
        api.regassign(s.out, (const void*)out);
        const uint64_t cap = wsr_cap(s.in) + wsr_cap(s.out);
        st.capBytes += cap - s.capBytes; s.capBytes = cap;
        s.ent = ent; s.inptr = in; s.ncubes = n;
        memcpy(s.xf, xf, WSR_XF); memcpy(s.origin, origin, WSR_ORIGIN);
        s.used = true;
        st.stored++; st.slotsUsed++;
        st.cubesStored += (uint64_t)n + on;
    }
    api.release(mob[1]);
    return r;
}
