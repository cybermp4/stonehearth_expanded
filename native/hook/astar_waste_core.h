// astar_waste_probe core (observe only): when a new A* search repeats an ended one with the same key (source entity, source
// cell, destination set), would reusing the ended one have been exact?
//   - after a CANCEL: would resuming the cancelled search (park instead of drop) give exactly what the fresh search does?
//     Exact iff right before the fresh search's pop N+1 (N = pops of the cancelled segment) its pop-order hash, open heap hash,
//     cost bound and heap flags equal the cancelled segment's at the cancel (same test as astar_skip_probe, skip_probe_core.h).
//   - after a SOLVE: would replaying the earlier path be exact? Exact iff the fresh search's first solve comes at the same pop
//     count with the same pop-order hash (same pops = same goal node and parent chain = same path).
//   - after a COST BOUND failure: would a failure memo be exact? Same test at the fresh search's cost-bound end.
// Interrupted comparisons (the fresh search is cancelled / restarted / destroyed before the comparison point) are split by
// whether the longest common power-of-two prefix of pops still matched (checkpoints after 1, 2, 4, ... pops).
// Shared by stonehearth_expanded.cpp (engine memory, SEH-guarded by the caller) and native\test\astar_waste_test.cpp (mini A* with the
// engine's field layout). Layout: see skip_probe_core.h.
#pragma once
#include <stdint.h>
#include "skip_probe_core.h"

enum { AWK_CANCEL, AWK_SOLVED, AWK_COSTBOUND, AWK_N };
enum { AW_EXACT, AW_DIV_POPS, AW_DIV_OPEN, AW_DIV_COST, AW_DIV_FLAGS, AW_DIV_ENDED, AW_DIV_NOEND, AW_INT_MATCH, AW_INT_DIV,
       AW_INT_SHORT, AW_N };
static const char* const kAwClassName[AW_N] = { "EXACT", "diverged: pops", "diverged: open heap", "diverged: cost bound",
    "diverged: heap flags", "diverged: ended earlier", "diverged: did not end at N", "interrupted, prefix matched",
    "interrupted, prefix differed", "interrupted before 1 pop" };
static const char* const kAwKindName[AWK_N] = { "cancelled", "solved", "cost_bound" };

static const int kAwCk = 28;                               // checkpoints after 2^0 .. 2^27 pops
struct AwCk { uint64_t h[kAwCk]; uint8_t n = 0; };          // h[k] = segment pop hash after 2^k pops; n = valid count
struct AwSnap {                                            // an ended segment, what a later same-key search is compared with
    uint32_t n = 0, cost = 0, flags = 0; uint64_t popHash = 0, openHash = 0; AwCk ck;
};

struct AwPf {                                              // per pathfinder (lives in PfRec): current segment + a running comparison
    uint64_t key = 0; uint32_t seg = 0; int64_t segStartMs = 0; AwCk ck; bool solvedInSeg = false;
    bool tgt = false; uint8_t tgtKind = 0, tgtDt = 0; uint32_t tgtSig = 0; float tgtPrevMs = 0; AwSnap snap;
    uint64_t liveKey = 0; void* twin = nullptr;            // registered live key; twin row when another live search had the key
};

static inline int awc_log2(uint32_t v) { int k = 0; while (v > 1) { v >>= 1; k++; } return k; }
// before each pop, after spc_before_pop updated the segment: keep the checkpoint when the pop count is a power of two
static inline void awc_checkpoint(AwCk& c, const SpSeg& s) {
    if (s.popN == 0) { c.n = 0; return; }
    if ((s.popN & (s.popN - 1)) != 0) return;
    const int k = awc_log2(s.popN);
    if (k < kAwCk && k == c.n) { c.h[k] = s.popHash; c.n = (uint8_t)(k + 1); }
}
// at the end of a segment (pf fields readable); withOpen: hash the open heap too (cancel snapshots only)
static inline void awc_snap(AwSnap& o, const SpSeg& s, const AwCk& c, uint64_t pf, bool withOpen) {
    o.n = s.popN; o.popHash = s.popHash; o.ck = c;
    o.cost = *(const uint32_t*)(pf + 0x13C); o.flags = spc_flags(pf);
    o.openHash = 0;
    if (withOpen) {
        const uint64_t b = *(const uint64_t*)(pf + 0x1A0), e = *(const uint64_t*)(pf + 0x1A8);
        o.openHash = e > b ? spc_open_hash(pf) : 0;          // empty / unreadable heap: 0 = unknown (never "exact")
    }
}
// before pop N+1 of the fresh search (s.popN == p.n): prev = cancel -> resume exact? prev = solved / cost bound -> it did not
// end at pop N as the old one did
static inline int awc_at_n(int prevKind, const AwSnap& p, const SpSeg& s, uint64_t pf) {
    if (prevKind != AWK_CANCEL) return s.popHash == p.popHash ? AW_DIV_NOEND : AW_DIV_POPS;
    if (s.popHash != p.popHash) return AW_DIV_POPS;
    if (p.openHash <= 1 || spc_open_hash(pf) != p.openHash) return AW_DIV_OPEN;
    if (*(const uint32_t*)(pf + 0x13C) != p.cost) return AW_DIV_COST;
    if (spc_flags(pf) != p.flags) return AW_DIV_FLAGS;
    return AW_EXACT;
}
// the fresh search ended before the comparison point resolved it. endKind: AWK_SOLVED / AWK_COSTBOUND for those ends,
// -2 for another exhaustion (unreachable / managed / max steps), -1 for an interruption (cancel, restart, destroy)
static inline int awc_at_end(int prevKind, const AwSnap& p, const SpSeg& s, const AwCk& c, int endKind) {
    if (endKind >= 0 && endKind == prevKind) return (s.popN == p.n && s.popHash == p.popHash) ? AW_EXACT : AW_DIV_POPS;
    if (endKind != -1) return AW_DIV_ENDED;                 // an exact repeat cannot end differently or earlier
    const int k = (int)(p.ck.n < c.n ? p.ck.n : c.n) - 1;
    if (k < 0) return AW_INT_SHORT;
    return p.ck.h[k] == c.h[k] ? AW_INT_MATCH : AW_INT_DIV;
}
