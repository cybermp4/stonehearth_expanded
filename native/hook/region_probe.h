// region_probe.h - region_probe=1 (dev only, off by default, observe only): who sets integer regions to an equal
// region, and whether that wakes the A* searches (docs\net_stream.md section 9: the host resends 53 Boxed<Region3i>
// objects, 78 % byte-identical, ~5 KB per tick).
//  - Boxed<Region<int,3>,1024>::Modify 0x4F1AB0 (boxed, std::function<void(Region3&)>*): every write of such a region,
//    from Lua (region:modify(fn), binding 0x160ED60) or native code. It always notifies the store afterwards (stream +
//    traces), changed or not. The probe hashes the region's cubes before and after (Region<int,3> at boxed+0x20, its
//    cube vector begin / end at boxed+0x28 / +0x30; the bytes as sent: min, max, tag per cube).
//  - Per call site (innermost two Lua frames, as remote_probe; "native" when no Lua frame): calls, equal calls,
//    cube bytes, and what happened during the call:
//    - OnDstChanged 0xB477C0 (pf, dst, reason) calls, i.e. destination traces that fire synchronously;
//    - "restart requested": the pathfinder's restart-pending flag pf+0x14D went from 0 to 1 in that call.
//  - Totals: OnDstChanged calls in and outside a region modify (traces fired later, buffered, show up outside), and
//    per reason string for the calls inside equal modifies.
// Output every minute: region_probe.tsv (+ region_probe_mNNN.tsv), cumulative, with game ticks.
// OnDstChanged is also hooked by astar_skip_probe and the parallel-A* mutator hooks; with either on, this probe
// counts modifies only (logged).
#pragma once
#include <cstdint>
#include <cstddef>

namespace rgpc {   // engine-free core (offline test: native\test\region_probe_test.cpp)
static const uint32_t kValueOff = 0x20, kCubesBegin = 0x28, kCubesEnd = 0x30;
// the cube bytes of a Boxed<Region3i> (begin / end of its vector); false if they do not look like a vector
inline bool cube_bytes(const uint8_t* boxed, const uint8_t** p, size_t* n) {
    const uint64_t b = *(const uint64_t*)(boxed + kCubesBegin), e = *(const uint64_t*)(boxed + kCubesEnd);
    if (e < b || e - b > (64u << 20) || (b == 0 && e != 0)) return false;
    *p = (const uint8_t*)b; *n = (size_t)(e - b);
    return true;
}
inline uint64_t hash_bytes(const uint8_t* p, size_t n) {
    uint64_t h = 14695981039346656037ull;
    for (size_t i = 0; i < n; i++) { h ^= p[i]; h *= 1099511628211ull; }
    return h ^ (uint64_t)n;
}
struct Snap { bool ok = false; size_t n = 0; uint64_t h = 0; };
inline Snap snap(const uint8_t* boxed) {
    Snap s; const uint8_t* p; size_t n;
    if (!cube_bytes(boxed, &p, &n)) return s;
    s.ok = true; s.n = n; s.h = hash_bytes(p, n);
    return s;
}
inline bool equal(const Snap& a, const Snap& b) { return a.ok && b.ok && a.n == b.n && a.h == b.h; }
}  // namespace rgpc

#ifndef REGION_PROBE_CORE_ONLY
// ---- the hooks (included by stonehearth_expanded.cpp after churn_probe.h: chp::rp_lua_site_seh / chp::t_L for the Lua site)
namespace rgp {
static volatile bool g_on;
static SRWLOCK g_lock = SRWLOCK_INIT;
struct SiteAgg { uint64_t calls = 0, equal = 0, bytes = 0, equalBytes = 0, dstEq = 0, restartEq = 0, dstCh = 0, restartCh = 0, bad = 0; };
static std::unordered_map<std::string, SiteAgg>* g_sites;
static std::unordered_map<uint64_t, uint64_t>* g_eqReasons;   // reason (const char*) -> OnDstChanged calls inside equal modifies
static uint64_t g_modifies, g_equalN, g_dstTotal, g_dstInModify, g_restartInModify;
// during the current modify (server thread; nested modifies keep their own counts through save / restore)
static int g_depth;
static uint64_t g_curDst, g_curRestart;
static std::vector<uint64_t> g_curReasons;
static gen4_t g_modifyOrig, g_dstOrig;

static rgpc::Snap snap_seh(uint64_t boxed) { __try { return rgpc::snap((const uint8_t*)boxed); } __except (EXCEPTION_EXECUTE_HANDLER) { return rgpc::Snap(); } }
static uint8_t pending_seh(uint64_t pf) { __try { return *(const uint8_t*)(pf + 0x14D); } __except (EXCEPTION_EXECUTE_HANDLER) { return 0xFF; } }

static uint64_t hk_modify(uint64_t boxed, uint64_t cb, uint64_t c, uint64_t d) {
    if (GetCurrentThreadId() != g_serverTid) return g_modifyOrig(boxed, cb, c, d);
    const rgpc::Snap before = snap_seh(boxed);
    char site[200] = "";
    lua_State* L = chp::t_L;
    if (!(L && chp::rp_lua_site_seh(L, site, sizeof(site)) > 0)) strcpy_s(site, "native");
    const uint64_t saveDst = g_curDst, saveRestart = g_curRestart;
    const size_t saveReasons = g_curReasons.size();
    g_curDst = 0; g_curRestart = 0;
    struct Depth { Depth() { g_depth++; } ~Depth() { g_depth--; } };   // also when the engine throws through Modify
    uint64_t r;
    { const Depth depth; r = g_modifyOrig(boxed, cb, c, d); }
    const rgpc::Snap after = snap_seh(boxed);
    const bool eq = rgpc::equal(before, after);
    AcquireSRWLockExclusive(&g_lock);
    g_modifies++;
    if (g_sites->size() < 20000 || g_sites->count(site)) {
        SiteAgg& a = (*g_sites)[site];
        a.calls++; a.bytes += after.n;
        if (!before.ok || !after.ok) a.bad++;
        if (eq) { a.equal++; a.equalBytes += after.n; a.dstEq += g_curDst; a.restartEq += g_curRestart; }
        else { a.dstCh += g_curDst; a.restartCh += g_curRestart; }
    }
    if (eq) {
        g_equalN++;
        for (size_t i = saveReasons; i < g_curReasons.size(); i++) (*g_eqReasons)[g_curReasons[i]]++;
    }
    ReleaseSRWLockExclusive(&g_lock);
    g_curReasons.resize(saveReasons);
    g_curDst = saveDst + g_curDst; g_curRestart = saveRestart + g_curRestart;   // an outer modify also saw them
    return r;
}
static uint64_t hk_dst(uint64_t pf, uint64_t dst, uint64_t reason, uint64_t d) {
    if (GetCurrentThreadId() != g_serverTid) return g_dstOrig(pf, dst, reason, d);
    const uint8_t pb = pending_seh(pf);
    const uint64_t r = g_dstOrig(pf, dst, reason, d);
    const uint8_t pa = pending_seh(pf);
    g_dstTotal++;
    if (g_depth > 0) {
        g_dstInModify++; g_curDst++;
        if (pb == 0 && pa == 1) { g_restartInModify++; g_curRestart++; }
        if (g_curReasons.size() < 4096) g_curReasons.push_back(reason);
    }
    return r;
}

static void dump_region(FILE* f) {
    std::vector<std::pair<std::string, SiteAgg>> sites; std::vector<std::pair<uint64_t, uint64_t>> reasons;
    uint64_t mods, eqN, dstT, dstM, rstM;
    AcquireSRWLockShared(&g_lock);
    for (auto& e : *g_sites) sites.push_back(e);
    for (auto& e : *g_eqReasons) reasons.push_back(e);
    mods = g_modifies; eqN = g_equalN; dstT = g_dstTotal; dstM = g_dstInModify; rstM = g_restartInModify;
    ReleaseSRWLockShared(&g_lock);
    fprintf(f, "# t_s %.1f game_ticks %llu region_probe: Boxed<Region3i> modifies %llu (equal %llu, %.1f %%); OnDstChanged %llu (inside a modify %llu, "
               "restart requested inside a modify %llu); OnDstChanged hook %s\n", ms_since_start() / 1000.0, (unsigned long long)g_phase.gameTicks,
            (unsigned long long)mods, (unsigned long long)eqN, mods ? 100.0 * eqN / mods : 0.0, (unsigned long long)dstT, (unsigned long long)dstM,
            (unsigned long long)rstM, g_dstOrig ? "on" : "off");
    std::sort(sites.begin(), sites.end(), [](auto& x, auto& y) { return x.second.equal > y.second.equal; });
    fprintf(f, "\nsection\tcalls\tequal\tequal_pct\tcube_bytes\tequal_cube_bytes\tdst_in_equal\trestart_in_equal\tdst_in_changed\trestart_in_changed\tunreadable\tsite\n");
    for (size_t i = 0; i < sites.size() && i < 2000; i++) {
        const SiteAgg& a = sites[i].second;
        fprintf(f, "site\t%llu\t%llu\t%.1f\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%s\n", (unsigned long long)a.calls, (unsigned long long)a.equal,
                a.calls ? 100.0 * a.equal / a.calls : 0.0, (unsigned long long)a.bytes, (unsigned long long)a.equalBytes, (unsigned long long)a.dstEq,
                (unsigned long long)a.restartEq, (unsigned long long)a.dstCh, (unsigned long long)a.restartCh, (unsigned long long)a.bad, sites[i].first.c_str());
    }
    std::sort(reasons.begin(), reasons.end(), [](auto& x, auto& y) { return x.second > y.second; });
    fprintf(f, "\nsection\tcalls\treason (OnDstChanged inside equal modifies)\n");
    char rs[120];
    for (auto& e : reasons) { copy_cstr_seh((const char*)e.first, rs, sizeof(rs)); fprintf(f, "reason\t%llu\t%s\n", (unsigned long long)e.second, rs); }
}
static void dump() {                                       // snapshot thread, every minute
    if (!g_on) return;
    static unsigned minute = 0; minute++;
    if (FILE* f = open_run_file(L"region_probe.tsv", L"w")) { dump_region(f); fclose(f); }
    wchar_t nm[64]; swprintf_s(nm, L"region_probe_m%03u.tsv", minute);
    if (FILE* f = open_run_file(nm, L"w")) { dump_region(f); fclose(f); }
}
static const Site kSiteModify = { 0x4F1AB0, {0x48,0x89,0x54,0x24,0x10,0x57,0x48,0x83,0xEC,0x30,0x48,0xC7,0x44,0x24,0x20,0xFE}, 5, "Boxed<Region3i>::Modify (region probe)" };
static const Site kSiteDst = { 0xB477C0, {0x48,0x89,0x54,0x24,0x10,0x55,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57}, 5, "AStar::OnDstChanged (region probe)" };
}   // namespace rgp
#endif
