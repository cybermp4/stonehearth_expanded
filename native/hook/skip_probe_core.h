// astar_skip_probe core (observe only): would continuing an A* search instead of restarting it have been exact?
// Shared by stonehearth_expanded.cpp (engine memory, SEH-guarded by the caller) and native\test\skip_probe_test.cpp (a mini A* with
// the engine's field layout). Layout used (stonehearthd 1.1.0.949, docs\re_astar_waste.md / re_astar_hotloop.md):
//   pathfinder: +0x13C max cost (float), +0x144 steps (u32, reset to 0 by RestartSearch), +0x14C heap dirty, +0x14F
//               heuristics stale, +0x1A0 / +0x1A8 open heap vector<Node*> begin / end, +0x2D8 node popped last
//   node (0x38): +0x00 parent Node*, +0x08 point (3 x i32), +0x18 Subspace*, +0x28 f, +0x2C g, +0x30 movement modifier
// Method: at the restart, keep the old segment's pop count N, an order hash of its pops and a positional hash of its open
// heap (the heap comparator has no tie-break, so the array order matters), the cost bound and the flags. The fresh search
// is EQUIVALENT iff right before its pop N+1 all of them match: it made the same N pops and holds the same open heap, with the
// same destination set as the continuation would have had, so from there on both behave identically.
#pragma once
#include <stdint.h>

static inline uint64_t spc_mix(uint64_t h, uint64_t v) { h ^= v + 0x9E3779B97F4A7C15ull + (h << 6) + (h >> 2); return h * 0xFF51AFD7ED558CCDull; }
static inline uint64_t spc_node_mix(uint64_t h, uint64_t n) {
    const int32_t* p = (const int32_t*)(n + 0x08);
    const uint64_t par = *(const uint64_t*)n;
    h = spc_mix(h, *(const uint64_t*)(n + 0x18));                                     // Subspace*
    h = spc_mix(h, ((uint64_t)(uint32_t)p[0] << 32) | (uint32_t)p[1]);
    h = spc_mix(h, ((uint64_t)*(const uint32_t*)(n + 0x30) << 32) | (uint32_t)p[2]);   // movement modifier, z
    h = spc_mix(h, *(const uint64_t*)(n + 0x28));                                     // f, g (bits)
    return spc_mix(h, par ? *(const uint64_t*)(par + 0x18) : 0);                      // parent's Subspace* (the path)
}
static inline uint64_t spc_open_hash(uint64_t pf) {         // 1 = implausible vector
    const uint64_t b = *(const uint64_t*)(pf + 0x1A0), e = *(const uint64_t*)(pf + 0x1A8);
    if (e < b || e - b > (64ull << 20)) return 1;
    uint64_t h = 0x5EEDull, i = 0;
    for (uint64_t q = b; q < e; q += 8, i++) { const uint64_t n = *(const uint64_t*)q; h = spc_mix(h, i); h = n ? spc_node_mix(h, n) : spc_mix(h, 0); }
    return spc_mix(h, i);
}
static inline uint32_t spc_flags(uint64_t pf) { return (uint32_t)*(const uint8_t*)(pf + 0x14C) | ((uint32_t)*(const uint8_t*)(pf + 0x14F) << 8); }

enum { SP_EQUIV, SP_DIV_POPS, SP_DIV_OPEN, SP_DIV_COST, SP_DIV_FLAGS, SP_END_SOLVED, SP_END_EXHAUSTED, SP_INT_DST, SP_INT_RESTART, SP_INT_DESTROYED, SP_N };
struct SpTarget { bool active = false, seeded = false; uint8_t trig = 0; uint32_t n = 0, batch = 0, cost = 0, flags = 0;
                  uint64_t popHash = 0, openHash = 0, closed = 0; double lostMs = 0; };
struct SpSeg { uint32_t popN = 0, lastSteps = 0xFFFFFFFFu; uint64_t popHash = 0; };

// restart that acts (before ClearNodes): start a comparison from the current segment
static inline void spc_start(SpTarget& t, const SpSeg& s, uint64_t pf, uint64_t closed, double lostMs, uint8_t trig) {
    t = SpTarget(); t.active = true; t.n = s.popN; t.popHash = s.popHash; t.openHash = spc_open_hash(pf);
    t.cost = *(const uint32_t*)(pf + 0x13C); t.flags = spc_flags(pf); t.closed = closed; t.lostMs = lostMs; t.batch = 1; t.trig = trig;
}
// pop hook, before the original: segment start (steps did not increase) and the comparison point. Returns a class or -1.
static inline int spc_before_pop(SpSeg& s, SpTarget& t, uint64_t pf, uint32_t steps) {
    if (steps <= s.lastSteps) { s.popN = 0; s.popHash = 0x9E3779B9ull; if (t.active) t.seeded = true; }
    s.lastSteps = steps;
    if (!(t.active && t.seeded && s.popN == t.n)) return -1;
    if (s.popHash != t.popHash) return SP_DIV_POPS;
    if (spc_open_hash(pf) != t.openHash) return SP_DIV_OPEN;
    if (*(const uint32_t*)(pf + 0x13C) != t.cost) return SP_DIV_COST;
    if (spc_flags(pf) != t.flags) return SP_DIV_FLAGS;
    return SP_EQUIV;
}
// astar_skip_probe=2: does a destination notification carry a new region? Region<double,3> = cube list, 0x38 B each:
// 6 doubles (min x y z, max x y z) at +0, int tag at +0x30, 4 padding bytes (not hashed: may be uninitialized).
// Order-sensitive (the same point set split differently counts as changed: conservative for "identical"). 0 = unreadable.
static inline uint64_t spc_region_hash(uint64_t cb, uint64_t ce) {
    if (ce < cb || (ce - cb) % 0x38 != 0 || (ce - cb) / 0x38 > 4096) return 0;
    uint64_t h = 0x7EC7ull;
    for (uint64_t c = cb; c < ce; c += 0x38) {
        for (int k = 0; k < 6; k++) h = spc_mix(h, *(const uint64_t*)(c + 8 * k));
        h = spc_mix(h, *(const uint32_t*)(c + 0x30));
    }
    h = spc_mix(h, (ce - cb) / 0x38);
    return h ? h : 1;
}
// Direct-mapped baseline table: per destination pointer the hash of its region at its last notification. A collision
// replaces the slot, so the older destination later reads "no baseline": never a false "identical".
enum { DRC_IDENT, DRC_CHANGED, DRC_NOBASE, DRC_UNREAD, DRC_N };
struct RcSlot { uint64_t dst, hash; };
static const uint32_t kRcBits = 18;                        // 2^18 slots x 16 B = 4 MB
static inline uint32_t spc_rc_slot(uint64_t dst) { return (uint32_t)((dst * 0x9E3779B97F4A7C15ull) >> (64 - kRcBits)); }
// One notification: classify against the baseline (an "added destination" call only sets it), then store the new hash.
static inline int spc_rc_classify(RcSlot* tab, uint64_t dst, uint64_t hash, bool added) {
    RcSlot& s = tab[spc_rc_slot(dst)];
    int cls;
    if (!hash) cls = DRC_UNREAD;
    else if (added || s.dst != dst || !s.hash) cls = DRC_NOBASE;
    else cls = s.hash == hash ? DRC_IDENT : DRC_CHANGED;
    s.dst = dst; s.hash = hash;                            // unreadable -> hash 0 = no baseline next time
    return cls;
}
// pop hook, after the original: the popped node joins the segment hash
static inline void spc_after_pop(SpSeg& s, uint64_t pf) {
    const uint64_t n = *(const uint64_t*)(pf + 0x2D8);
    if (n) { s.popHash = spc_node_mix(s.popHash, n); s.popN++; }
}
