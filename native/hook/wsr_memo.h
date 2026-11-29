// wsr_memo.h - memo of an entity's region in world space (memory_levers.md lever 1; docs\wsr_memo.md). Off by default.
//   wsr_memo=1   FUN_180696C70(out, in, shared_ptr<Entity> by value) is served from a per-(entity, input region) slot when
//                its input region (header + cubes), the entity's world transform (0xACAC50: position + quaternion) and the
//                model origin (mob+0x1C0) are byte-equal to the call that filled the slot. The answer is a pure function
//                of exactly those (wsr_memo_core.h), so no invalidation events are needed. A hit builds `out` with the
//                engine's own Region copy constructor and releases the entity shared_ptr as 0x696C70 does.
//   wsr_memo=2   verify: every would-be hit also runs the engine, compares header, cubes and flag, keeps the engine's
//                answer and counts mismatches (a mismatch empties that slot).
// Server thread only; other threads and nested calls go straight to the engine. RAM: the slot array (16384 x ~0.25 KB)
// plus the cube vectors the slots hold, capped at WSR_BUDGET (64 MB; past it misses are not stored).
// Included by stonehearth_expanded.cpp after engine_survey.h (uses install_hook via instTo, shared_release, logf, g_feat,
// g_engBase, g_serverTid, g_qpf, g_phase).
#pragma once
#include "wsr_memo_core.h"

static const Site kSiteWsr = { 0x696C70, {0x48,0x8B,0xC4,0x4C,0x89,0x40,0x18,0x55,0x57,0x41,0x56,0x48,0x8D,0xA8,0x58,0xFF}, 7,
                               "entity region -> world space (0x696C70)" };
static const uint32_t kRvaGetMobCached = 0x6262C0, kRvaWorldXf = 0xACAC50, kRvaRegionCopy = 0x2EC220, kRvaRegionAssignW = 0xBA4D50;
static gen4_t g_wsrOrig;
static WsrSlot* g_wsrSlots;
static WsrStats g_wsrSt;                                   // server thread writes, snapshot thread reads (counters only)
static WsrApi g_wsrApi;
static thread_local int t_wsrDepth;
static uint64_t g_wsrTimed[3], g_wsrTicks[3];              // sampled call times: 0 hit, 1 miss, 2 straight to the engine
static uint32_t g_wsrSample;

static void* wsr_getmob(void* e, uint64_t* sp) { return ((void* (*)(void*, uint64_t*))(g_engBase + kRvaGetMobCached))(e, sp); }
static void* wsr_worldxf(void* m, uint8_t* xf, uint64_t* p) { return ((void* (*)(void*, uint8_t*, uint64_t*))(g_engBase + kRvaWorldXf))(m, xf, p); }
static void* wsr_regcopy(void* o, const void* s) { return ((void* (*)(void*, const void*))(g_engBase + kRvaRegionCopy))(o, s); }
static void* wsr_regassign(void* d, const void* s) { return ((void* (*)(void*, const void*))(g_engBase + kRvaRegionAssignW))(d, s); }
static void wsr_release(uint64_t ctrl) { shared_release(ctrl); }
static void wsr_wrelease(uint64_t ctrl) {                  // weak_ptr release, as 0x696C70 drops 0xACAC50's parent: +0xC, vtbl[1]
    if (!ctrl) return;
    if (InterlockedDecrement((volatile LONG*)(ctrl + 0xC)) == 0) ((void (*)(uint64_t)) * (uint64_t*)(*(uint64_t*)ctrl + 8))(ctrl);
}
static uint64_t wsr_orig(uint64_t out, uint64_t in, uint64_t spp, uint64_t d) { return g_wsrOrig(out, in, spp, d); }

static uint64_t hk_wsr(uint64_t out, uint64_t in, uint64_t spp, uint64_t d) {
    if (t_wsrDepth || GetCurrentThreadId() != g_serverTid) return g_wsrOrig(out, in, spp, d);
    struct Depth { Depth() { t_wsrDepth++; } ~Depth() { t_wsrDepth--; } } depth;
    const bool timed = (++g_wsrSample & 63) == 0;          // 1 call in 64 is timed
    if (!timed) return wsr_call(g_wsrApi, g_wsrSlots, g_wsrSt, g_feat.wsrMemo, out, in, spp);
    const uint64_t h0 = g_wsrSt.hits, s0 = g_wsrSt.stored + g_wsrSt.passBudget + g_wsrSt.noEntry + g_wsrSt.otherKey
                        + g_wsrSt.regionChanged + g_wsrSt.xfChanged + g_wsrSt.originChanged;
    LARGE_INTEGER q0; QueryPerformanceCounter(&q0);
    const uint64_t r = wsr_call(g_wsrApi, g_wsrSlots, g_wsrSt, g_feat.wsrMemo, out, in, spp);
    LARGE_INTEGER q1; QueryPerformanceCounter(&q1);
    const int k = g_wsrSt.hits != h0 ? 0 : (g_wsrSt.stored + g_wsrSt.passBudget + g_wsrSt.noEntry + g_wsrSt.otherKey
                  + g_wsrSt.regionChanged + g_wsrSt.xfChanged + g_wsrSt.originChanged) != s0 ? 1 : 2;
    g_wsrTimed[k]++; g_wsrTicks[k] += (uint64_t)(q1.QuadPart - q0.QuadPart);
    return r;
}

template <typename InstTo>
static void wsr_install(uint8_t* eng, InstTo&& instTo) {
    if (!g_feat.wsrMemo) return;
    g_wsrSlots = (WsrSlot*)calloc(WSR_SLOTS, sizeof(WsrSlot));   // zero = empty, valid Regions
    if (!g_wsrSlots) { logf("wsr_memo: OFF (no memory for the slots)"); return; }
    g_wsrApi = WsrApi{ wsr_getmob, wsr_worldxf, wsr_regcopy, wsr_regassign, wsr_release, wsr_orig, wsr_wrelease };
    g_wsrOrig = (gen4_t)instTo(kSiteWsr, (void*)hk_wsr, (void**)&g_wsrOrig);
    logf("wsr_memo (entity region -> world space memo, 0x696C70; %u slots, budget %llu MB, regions up to %u cubes): %s",
         WSR_SLOTS, (unsigned long long)(WSR_BUDGET >> 20), WSR_MAXCUBES,
         g_wsrOrig ? (g_feat.wsrMemo >= 2 ? "ON + verify every hit" : "ON") : "OFF (hook failed)");
}
static void wsr_line(char* buf, size_t n) {
    const WsrStats s = g_wsrSt;
    const double ticks = g_phase.gameTicks ? (double)g_phase.gameTicks : 1.0, qus = 1e6 / (double)g_qpf.QuadPart;
    const uint64_t misses = s.noEntry + s.otherKey + s.regionChanged + s.xfChanged + s.originChanged;
    _snprintf_s(buf, n, _TRUNCATE,
        "%llu calls (%.0f per tick), hits %llu (%.1f %%), misses %llu (no entry %llu, other key %llu, region %llu, transform %llu, origin %llu), "
        "straight to the engine: no entity %llu, empty %llu, big %llu, no mob %llu, not stored (budget) %llu; verify %llu compared, %llu mismatches "
        "(cube padding only, not mismatches: %llu); "
        "sampled us/call: hit %.2f, miss %.2f, engine-only %.2f; slots used %llu of %u, cubes held %llu, capacity %.1f MB + slots %.1f MB",
        (unsigned long long)s.calls, s.calls / ticks, (unsigned long long)s.hits, s.calls ? 100.0 * s.hits / s.calls : 0.0,
        (unsigned long long)misses, (unsigned long long)s.noEntry, (unsigned long long)s.otherKey, (unsigned long long)s.regionChanged,
        (unsigned long long)s.xfChanged, (unsigned long long)s.originChanged, (unsigned long long)s.passNoEnt, (unsigned long long)s.passEmpty,
        (unsigned long long)s.passBig, (unsigned long long)s.passNoMob, (unsigned long long)s.passBudget, (unsigned long long)s.verified,
        (unsigned long long)s.mismatch, (unsigned long long)s.padOnly,
        g_wsrTimed[0] ? g_wsrTicks[0] * qus / g_wsrTimed[0] : 0.0, g_wsrTimed[1] ? g_wsrTicks[1] * qus / g_wsrTimed[1] : 0.0,
        g_wsrTimed[2] ? g_wsrTicks[2] * qus / g_wsrTimed[2] : 0.0,
        (unsigned long long)s.slotsUsed, WSR_SLOTS, (unsigned long long)s.cubesStored, s.capBytes / 1048576.0,
        (double)WSR_SLOTS * sizeof(WsrSlot) / 1048576.0);
}
static uint32_t g_wsrRecLogged;                           // verify mismatch records already in hook.log (snapshot thread)
static void wsr_log() {                                    // snapshot thread, every minute
    if (!g_wsrOrig) return;
    char buf[1400]; wsr_line(buf, sizeof(buf));
    logf("wsr_memo: %s", buf);
    const uint32_t n = g_wsrSt.nrec < WSR_MISREC ? g_wsrSt.nrec : WSR_MISREC;   // a record is complete before nrec counts it
    for (; g_wsrRecLogged < n; g_wsrRecLogged++) {
        const WsrMisRec& m = g_wsrSt.rec[g_wsrRecLogged];
        const double* xo = (const double*)m.xf; const double* o = (const double*)m.origin;
        const double* co = (const double*)m.cubeOld; const double* cn = (const double*)m.cubeNew;
        logf("wsr_memo: verify MISMATCH %u: entity %p, header %08x/%08x -> %08x/%08x, cubes %u -> %u, flag %u, first differing cube %d; "
             "pos %.3f %.3f %.3f, quat %.4f %.4f %.4f %.4f, origin %.3f %.3f %.3f; "
             "memo cube %.3f %.3f %.3f .. %.3f %.3f %.3f tag %u pad %08x, engine cube %.3f %.3f %.3f .. %.3f %.3f %.3f tag %u pad %08x",
             g_wsrRecLogged + 1, (void*)m.ent, m.hdrOld[0], m.hdrOld[1], m.hdrNew[0], m.hdrNew[1], m.nOld, m.nNew, (unsigned)m.flagNew,
             m.idx == ~0u ? -1 : (int)m.idx, xo[0], xo[1], xo[2], xo[3], xo[4], xo[5], xo[6], o[0], o[1], o[2],
             co[0], co[1], co[2], co[3], co[4], co[5], *(const uint32_t*)(m.cubeOld + 0x30), *(const uint32_t*)(m.cubeOld + 0x34),
             cn[0], cn[1], cn[2], cn[3], cn[4], cn[5], *(const uint32_t*)(m.cubeNew + 0x30), *(const uint32_t*)(m.cubeNew + 0x34));
    }
}
static void wsr_summary(FILE* f) {                         // summary.txt rows
    if (!g_wsrOrig) return;
    const WsrStats s = g_wsrSt;
    fprintf(f, "wsr_memo\t%d\nwsr_calls\t%llu\nwsr_hits\t%llu\nwsr_verified\t%llu\nwsr_mismatches\t%llu\nwsr_padding_only\t%llu\nwsr_capacity_mb\t%.1f\n",
            g_feat.wsrMemo, (unsigned long long)s.calls, (unsigned long long)s.hits, (unsigned long long)s.verified, (unsigned long long)s.mismatch,
            (unsigned long long)s.padOnly,
            s.capBytes / 1048576.0 + (double)WSR_SLOTS * sizeof(WsrSlot) / 1048576.0);
}
