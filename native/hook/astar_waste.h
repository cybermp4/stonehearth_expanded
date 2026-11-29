// ---- astar_waste_probe=1 (needs astar_log=2; observe only: no engine state is changed). Roadmap sections 2 / 3, docs\wasted_searches.md.
//      Who throws A* work away, and could any of it be reused exactly?
//      1. Cancel causes: at every cancel (the last destination of a running search is removed and its segment did search work),
//         the Lua stack of the remove_destination call (AStar::remove_destination 0xB4AA20 from the Lua binding; the running
//         lua_State comes from the luabind dispatch's lua_gettop, IAT hook) -> signature of up to 8 Lua frames above the
//         pathfinder plumbing (astar_search.lua / pathfinder_component.lua): _on_position_changed, stop_thinking + the AI
//         frames that called it, _on_destination_destroyed, ACE timers ... A cancel without a Lua caller is "<native>".
//      2. Same-key repeats: every ended segment (cancelled / first solve / cost bound) is kept for 30 s under the astar_log
//         key (source entity, source cell, destination set; pf_probe_seh). When a NEW pathfinder's first segment starts with
//         that key, astar_waste_core.h tells by observation whether reuse would have been exact:
//           cancel -> park + resume, solved -> path replay, cost bound -> failure memo.
//      Output: astar_waste.tsv every minute (with astar_sites.tsv). Server thread only (astar_log requires astar_parallel=0);
//      the snapshot thread reads the aggregates under g_awLock. Lock order: g_pfLock -> g_awLock.
#pragma once
#include "astar_waste_core.h"

static volatile bool g_awOn;
static SRWLOCK g_awLock = SRWLOCK_INIT;
struct AwEnded { int64_t tMs = 0; uint64_t pf = 0; uint8_t kind = 0; uint32_t sig = 0; float segMs = 0; const PfSite* site = nullptr; AwSnap snap; };
static std::unordered_map<uint64_t, AwEnded>* g_awEnded;   // key -> latest ended segment with that key
struct AwSig { uint64_t n = 0, closed = 0, agedN = 0, noPop = 0; double ms = 0, ageMs = 0; uint64_t rep[AW_N] = {}; double repSaved[AW_N] = {}; };
// concurrent duplicates: a search whose segment starts while another live search has the same key (e.g. find_path_to_entity
// and find_path_to_reachable_entity of one hearthling to one item from one cell: different "managed" flag, two engine searches)
struct AwLive { uint32_t n = 0; const PfSite* site = nullptr; };
static std::unordered_map<uint64_t, AwLive>* g_awLive;     // key -> live searches with it (and the first one's site)
struct AwTwin { uint64_t starts = 0, n[AWK_N + 1] = {}; double ms[AWK_N + 1] = {}; };   // by how the twin ended ([AWK_N]: other ends)
static std::unordered_map<std::string, AwTwin>* g_awTwins; // "first site -> this site"
static void aw_live_drop_locked(AwPf& a) {                 // g_awLock held
    if (!a.liveKey) return;
    auto it = g_awLive->find(a.liveKey);
    if (it != g_awLive->end() && --it->second.n == 0) g_awLive->erase(it);
    a.liveKey = 0; a.twin = nullptr;
}
static std::unordered_map<std::string, uint32_t>* g_awSigIds;
static std::vector<std::string>* g_awSigNames;
static std::vector<AwSig>* g_awSigs;
struct AwRep { uint64_t n = 0; double savedMs = 0, freshMs = 0; };
static AwRep g_awRep[AWK_N][3][AW_N];                     // previous kind x time since it ended (<= 2 / 5 / 30 s) x class
static const char* const kAwDtName[3] = { "<=2s", "<=5s", "<=30s" };
struct AwSiteRep { uint64_t ended[AWK_N] = {}; double endedMs[AWK_N] = {}; uint64_t rep[AWK_N] = {}, exact[AWK_N] = {}; double exactMs[AWK_N] = {}; };
static std::unordered_map<const PfSite*, AwSiteRep>* g_awSite;   // by the action site of the search that ended / repeated
static uint64_t g_awLuaOk, g_awLuaBadTop, g_awLuaNone, g_awLuaFault, g_awNative, g_awCancels, g_awEmptyOpen, g_awDirtySnap, g_awTargets, g_awPrunes;

// ---- the running lua_State at a Lua -> engine call: luabind's dispatch calls lua_gettop(L) first (IAT hook, server thread)
typedef int (*aw_gettop_t)(lua_State*);
static aw_gettop_t p_awGettopOrig;
static thread_local lua_State* t_awL;
static int hk_aw_gettop(lua_State* L) { t_awL = L; return p_awGettopOrig(L); }
// AStar::remove_destination 0xB4AA20: callers are the Lua binding and OnSolved 0xB4D7E0 (6445 B; removes the solved destination)
static const Site kSiteAwRemoveDst = { 0xB4AA20, {0x48,0x89,0x54,0x24,0x10,0x55,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57}, 5, "AStar::remove_destination" };
static gen4_t g_awRemoveDstOrig;
static thread_local lua_State* t_awRemoveL;               // non-null while remove_destination runs for a Lua caller
struct AwPre { uint64_t pf = 0, openHash = 0; uint32_t cost = 0, flags = 0; };
static thread_local AwPre t_awPre;                         // the search state right BEFORE the removal = what a park would keep
static void aw_pre_seh(AwPre& o, uint64_t pf) {
    __try {
        const uint64_t b = *(const uint64_t*)(pf + 0x1A0), e = *(const uint64_t*)(pf + 0x1A8);
        o.openHash = e > b ? spc_open_hash(pf) : 0;
        o.cost = *(const uint32_t*)(pf + 0x13C); o.flags = spc_flags(pf); o.pf = pf;
    } __except (EXCEPTION_EXECUTE_HANDLER) { o.pf = 0; }
}
static uint64_t hk_aw_remove_dst(uint64_t pf, uint64_t b, uint64_t c, uint64_t d) {
    const uint64_t ret = (uint64_t)_ReturnAddress() - g_engBase;
    const bool fromSolved = ret >= 0xB4D7E0 && ret < 0xB4D7E0 + 6445;
    lua_State* prev = t_awRemoveL; const AwPre prevPre = t_awPre;
    t_awRemoveL = fromSolved ? nullptr : t_awL;
    t_awPre = AwPre();
    if (!fromSolved && *(const uint8_t*)(pf + 0x138) == 0) aw_pre_seh(t_awPre, pf);   // +0x138 != 0: exhausted already (hk_pf_exhausted)
    const uint64_t r = g_awRemoveDstOrig(pf, b, c, d);
    t_awRemoveL = prev; t_awPre = prevPre;
    return r;
}
// up to 8 Lua frames above the pathfinder plumbing: "file:line < file:line ..." (file = basename without .lua, "ace:" prefix
// for stonehearth_ace). Returns 0 no Lua frame, 1 ok (innermost Lua frame is astar_search.lua), 2 ok but another innermost
// frame, -1 fault.
static int aw_lua_sig_seh(lua_State* L, char* out, size_t outLen) {
    __try {
        lua_Debug ar; size_t pos = 0; int frames = 0, lua = 0; bool topOk = false;
        out[0] = 0;
        for (int level = 0; level < 32 && frames < 8; level++) {
            memset(&ar, 0, sizeof(ar));
            if (!p_lua_getstack(L, level, &ar)) break;
            if (!p_lua_getinfo(L, "Sl", &ar)) continue;
            if (!ar.what || (ar.what[0] != 'L' && ar.what[0] != 'm') || ar.currentline <= 0) continue;
            const char* src = ar.short_src;
            if (lua++ == 0) topOk = strstr(src, "astar_search") != nullptr;
            if (strstr(src, "components/pathfinder/")) continue;
            const char* b = strrchr(src, '/'); b = b ? b + 1 : src;
            size_t n = strlen(b); if (n > 4 && !strcmp(b + n - 4, ".lua")) n -= 4; if (n > 72) n = 72;
            char nm[80]; memcpy(nm, b, n); nm[n] = 0;
            const bool ace = strstr(src, "stonehearth_ace") != nullptr || strstr(src, "_ace/") != nullptr;
            int w = _snprintf_s(out + pos, outLen - pos, _TRUNCATE, "%s%s%s:%d", frames ? " < " : "", ace ? "ace:" : "", nm, ar.currentline);
            if (w < 0) break;
            pos += (size_t)w; frames++;
        }
        return lua == 0 ? 0 : (topOk ? 1 : 2);
    } __except (EXCEPTION_EXECUTE_HANDLER) { out[0] = 0; return -1; }
}
static uint32_t aw_sig_id_locked(const char* s) {          // g_awLock held
    auto it = g_awSigIds->find(s);
    if (it != g_awSigIds->end()) return it->second;
    if (g_awSigNames->size() >= 20000) return 0;           // "<other signatures>"
    const uint32_t id = (uint32_t)g_awSigNames->size();
    g_awSigIds->emplace(s, id); g_awSigNames->push_back(s); g_awSigs->push_back(AwSig());
    return id;
}
// a possible cancel (OnExhausted from RemoveDstInternal), before g_pfLock: the cause signature. The walk's status goes to
// t_awSigStatus; aw_outcome_locked counts it only if the outcome really is a cancel (not an end after a solve).
static thread_local int t_awSigStatus;                     // 1 ok, 2 innermost frame not astar_search, 0 no Lua frame, -1 fault, -3 native
static uintptr_t g_awLuaLo, g_awLuaHi;                      // lua-5.1.5.dll range (set by aw_init)
// The engine code that called the Lua that cancelled: up to 10 stonehearthd RVAs right above the first block of Lua frames on
// the native stack (e.g. the AI's execution frame stopping a branch, a trace firing, a timer). " | native b4aa20<..." or "".
static void aw_native_caller(char* out, size_t outLen) {
    out[0] = 0;
    void* fr[64]; const USHORT n = RtlCaptureStackBackTrace(1, 64, fr, nullptr);
    int i = 0;
    while (i < n && !((uintptr_t)fr[i] >= g_awLuaLo && (uintptr_t)fr[i] < g_awLuaHi)) i++;   // first Lua frame
    while (i < n && ((uintptr_t)fr[i] >= g_awLuaLo && (uintptr_t)fr[i] < g_awLuaHi)) i++;    // past the Lua block
    size_t pos = 0; int m = 0;
    for (; i < n && m < 10; i++) {
        const uintptr_t a = (uintptr_t)fr[i];
        if (a >= g_awLuaLo && a < g_awLuaHi) break;        // the next Lua block: stop
        if (a < g_engBase || a >= g_engBase + kEngineSizeOfImage) continue;
        const int w = _snprintf_s(out + pos, outLen - pos, _TRUNCATE, "%s%x", m ? "<" : " | native ", (unsigned)(a - g_engBase));
        if (w < 0) break;
        pos += (size_t)w; m++;
    }
}
static uint32_t aw_cancel_sig() {
    char buf[800], nat[200]; const char* s;
    int r = -3;
    if (t_awRemoveL) {
        r = aw_lua_sig_seh(t_awRemoveL, buf + 1, sizeof(buf) - 1);
        if (r == 2) buf[0] = '!';                          // innermost Lua frame not astar_search.lua: L may be another state
        if (r == 1 || r == 2) {
            aw_native_caller(nat, sizeof(nat));
            const size_t l = strlen(buf); _snprintf_s(buf + l, sizeof(buf) - l, _TRUNCATE, "%s", nat);
        }
        s = r == 1 ? buf + 1 : r == 2 ? buf : r == 0 ? "<no Lua frame>" : "<Lua stack fault>";
    } else s = "<native (no Lua caller)>";
    t_awSigStatus = r;
    AcquireSRWLockExclusive(&g_awLock);
    const uint32_t id = aw_sig_id_locked(s);
    ReleaseSRWLockExclusive(&g_awLock);
    return id;
}

static void aw_init() {
    g_awEnded = new std::unordered_map<uint64_t, AwEnded>();
    g_awSigIds = new std::unordered_map<std::string, uint32_t>();
    g_awSigNames = new std::vector<std::string>(); g_awSigs = new std::vector<AwSig>();
    g_awSite = new std::unordered_map<const PfSite*, AwSiteRep>();
    g_awLive = new std::unordered_map<uint64_t, AwLive>(); g_awTwins = new std::unordered_map<std::string, AwTwin>();
    aw_sig_id_locked("<other signatures>");                // id 0
    MODULEINFO mi = {}; HMODULE lm = GetModuleHandleW(L"lua-5.1.5.dll");
    if (lm && GetModuleInformation(GetCurrentProcess(), lm, &mi, sizeof(mi))) { g_awLuaLo = (uintptr_t)mi.lpBaseOfDll; g_awLuaHi = g_awLuaLo + mi.SizeOfImage; }
}
static inline int aw_dt_bucket(int64_t dt) { return dt <= 2000 ? 0 : dt <= 5000 ? 1 : 2; }
static void aw_resolve(PfRec& r, int cls) {                // g_pfLock held (server thread)
    AwPf& a = r.aw;
    if (!a.tgt) return;
    a.tgt = false;
    const double fresh = r.segMs;                          // the fresh segment's booked work so far
    const double saved = cls == AW_EXACT ? a.tgtPrevMs : cls == AW_INT_MATCH ? fresh : 0.0;
    AcquireSRWLockExclusive(&g_awLock);
    AwRep& x = g_awRep[a.tgtKind][a.tgtDt][cls]; x.n++; x.savedMs += saved; x.freshMs += fresh;
    if (a.tgtKind == AWK_CANCEL && a.tgtSig < g_awSigs->size()) { AwSig& g = (*g_awSigs)[a.tgtSig]; g.rep[cls]++; g.repSaved[cls] += saved; }
    AwSiteRep& s = (*g_awSite)[r.site]; s.rep[a.tgtKind]++;
    if (cls == AW_EXACT) { s.exact[a.tgtKind]++; s.exactMs[a.tgtKind] += saved; }
    ReleaseSRWLockExclusive(&g_awLock);
}
static int aw_at_n_seh(int k, const AwSnap& p, const SpSeg& s, uint64_t pf) {
    __try { return awc_at_n(k, p, s, pf); } __except (EXCEPTION_EXECUTE_HANDLER) { return AW_DIV_OPEN; }
}
static bool aw_snap_seh(AwSnap& o, const SpSeg& s, const AwCk& c, uint64_t pf, bool withOpen) {
    __try { awc_snap(o, s, c, pf, withOpen); return true; } __except (EXCEPTION_EXECUTE_HANDLER) { return false; }
}
// pop hook, after spc_before_pop updated r.spSeg (g_pfLock NOT held; server thread is the only writer of g_pfs)
static void aw_before_pop(PfRec& r, uint64_t pf) {
    AwPf& a = r.aw; const SpSeg& s = r.spSeg;
    if (s.popN == 0) {                                     // a new segment (first pop of the search or after a restart)
        if (a.tgt) aw_resolve(r, awc_at_end(a.tgtKind, a.snap, s, a.ck, -1));   // the old segment restarted: interrupted
        a.seg++; a.segStartMs = (int64_t)ms_since_start(); a.solvedInSeg = false;
        PfProbe pr; pf_probe_seh(pf, false, &pr); a.key = pr.key;
        AcquireSRWLockExclusive(&g_awLock);
        aw_live_drop_locked(a);                            // the previous segment's registration
        if (a.key) {
            AwLive& L = (*g_awLive)[a.key];
            if (L.n > 0 && a.seg == 1) {                   // (a new pathfinder; restarts of a live one are not new twins)
                AwTwin& tw = (*g_awTwins)[(L.site ? L.site->action : std::string("?")) + " -> " + (r.site ? r.site->action : std::string("?"))];
                tw.starts++; a.twin = &tw;
            } else if (L.n == 0) L.site = r.site;
            L.n++; a.liveKey = a.key;
        }
        ReleaseSRWLockExclusive(&g_awLock);
        if (a.seg == 1 && a.key) {                         // only a new pathfinder's first segment is a "repeat request"
            AcquireSRWLockExclusive(&g_awLock);
            auto it = g_awEnded->find(a.key);
            if (it != g_awEnded->end() && it->second.pf != pf && a.segStartMs - it->second.tMs <= 30000) {
                const AwEnded& e = it->second;
                a.tgt = true; a.tgtKind = e.kind; a.tgtDt = (uint8_t)aw_dt_bucket(a.segStartMs - e.tMs); a.tgtSig = e.sig;
                a.tgtPrevMs = e.segMs; a.snap = e.snap; g_awTargets++;
            }
            ReleaseSRWLockExclusive(&g_awLock);
        }
    }
    awc_checkpoint(a.ck, s);
    if (a.tgt && s.popN == a.snap.n) aw_resolve(r, aw_at_n_seh(a.tgtKind, a.snap, s, pf));
}
// pf_outcome, g_pfLock held: kind = final kind (PK_*), segMs = the segment work just charged, sig = aw_cancel_sig() or 0
static void aw_outcome_locked(PfRec& r, uint64_t pf, int kind, double segMs, uint64_t closed, uint32_t sig) {
    AwPf& a = r.aw; const SpSeg& s = r.spSeg;
    const int endKind = kind == PK_SOLVED ? AWK_SOLVED : kind == PK_COSTBOUND ? AWK_COSTBOUND
                      : (kind == PK_UNREACH || kind == PK_NOSEED || kind == PK_MANAGED || kind == PK_MAXSTEPS || kind == PK_OTHER) ? -2 : -1;
    if (a.tgt) aw_resolve(r, awc_at_end(a.tgtKind, a.snap, s, a.ck, endKind));
    const int rec = kind == PK_CANCELLED ? AWK_CANCEL : (kind == PK_SOLVED && !a.solvedInSeg) ? AWK_SOLVED : kind == PK_COSTBOUND ? AWK_COSTBOUND : -1;
    const bool firstSolve = kind == PK_SOLVED && !a.solvedInSeg;
    if (kind == PK_SOLVED) a.solvedInSeg = true;
    if (a.liveKey && (endKind == -2 || kind == PK_COSTBOUND || kind == PK_CANCELLED || firstSolve)) {   // the search is over for its key
        AcquireSRWLockExclusive(&g_awLock);
        if (a.twin) { AwTwin& tw = *(AwTwin*)a.twin; const int k = rec >= 0 ? rec : AWK_N; tw.n[k]++; tw.ms[k] += segMs; }
        aw_live_drop_locked(a);
        ReleaseSRWLockExclusive(&g_awLock);
    }
    if (rec < 0 && kind != PK_CANCELLED) return;
    const int64_t now = (int64_t)ms_since_start();
    AwEnded e; bool keep = rec >= 0 && s.popN > 0 && a.key && a.seg;
    if (keep) {
        keep = aw_snap_seh(e.snap, s, a.ck, pf, false);
        if (rec == AWK_CANCEL) {                           // open heap, cost bound, flags as they were before the removal
            const AwPre& p = t_awPre;
            if (p.pf == pf) { e.snap.openHash = p.openHash; e.snap.cost = p.cost; e.snap.flags = p.flags; } else e.snap.openHash = 0;
        }
        e.tMs = now; e.pf = pf; e.kind = (uint8_t)rec; e.sig = sig; e.segMs = (float)segMs; e.site = r.site;
    }
    AcquireSRWLockExclusive(&g_awLock);
    if (keep) {
        if (rec == AWK_CANCEL && !e.snap.openHash) g_awEmptyOpen++;
        if (rec == AWK_CANCEL && (e.snap.flags & 0xFFFF)) g_awDirtySnap++;   // heap dirty / h stale at the cancel: a resume compares conservatively
        (*g_awEnded)[a.key] = e;
        if (g_awEnded->size() > 60000) {                   // keep only what can still match (30 s)
            for (auto i = g_awEnded->begin(); i != g_awEnded->end();) if (now - i->second.tMs > 30000) i = g_awEnded->erase(i); else ++i;
            g_awPrunes++;
        }
    }
    if (rec >= 0) { AwSiteRep& sr = (*g_awSite)[r.site]; sr.ended[rec]++; sr.endedMs[rec] += segMs; }
    if (kind == PK_CANCELLED && sig < g_awSigs->size()) {
        AwSig& g = (*g_awSigs)[sig]; g.n++; g.ms += segMs; g.closed += closed;
        if (a.seg) { g.agedN++; g.ageMs += (double)(now - a.segStartMs); } else g.noPop++;   // (no pop: stopped before its first step)
        g_awCancels++;
        const int st = t_awSigStatus;
        if (st == 1) g_awLuaOk++; else if (st == 2) g_awLuaBadTop++; else if (st == 0) g_awLuaNone++; else if (st == -1) g_awLuaFault++; else g_awNative++;
    }
    ReleaseSRWLockExclusive(&g_awLock);
}
static void aw_end_locked(PfRec& r) {                      // Lua destroy() / freed, g_pfLock held: a running comparison is interrupted
    if (r.aw.tgt) aw_resolve(r, awc_at_end(r.aw.tgtKind, r.aw.snap, r.spSeg, r.aw.ck, -1));
    if (r.aw.liveKey) {
        AcquireSRWLockExclusive(&g_awLock);
        if (r.aw.twin) { AwTwin& tw = *(AwTwin*)r.aw.twin; tw.n[AWK_N]++; tw.ms[AWK_N] += r.segMs; }
        aw_live_drop_locked(r.aw);
        ReleaseSRWLockExclusive(&g_awLock);
    }
}

static void aw_dump() {                                    // snapshot thread, every minute (from astar_log_dump)
    if (!g_awOn) return;
    struct Row { std::string name; AwSig s; };
    std::vector<Row> sigs; AwRep rep[AWK_N][3][AW_N]; std::vector<std::pair<std::string, AwSiteRep>> sites;
    std::vector<std::pair<std::string, AwTwin>> twins;
    uint64_t ok, bad, none, fault, native, cancels, emptyOpen, dirty, targets, prunes; size_t ended;
    AcquireSRWLockShared(&g_awLock);
    for (size_t i = 0; i < g_awSigs->size(); i++) if ((*g_awSigs)[i].n) sigs.push_back({ (*g_awSigNames)[i], (*g_awSigs)[i] });
    memcpy(rep, g_awRep, sizeof(rep));
    for (auto& e : *g_awSite) sites.push_back({ e.first ? e.first->action : std::string("?"), e.second });
    for (auto& e : *g_awTwins) twins.push_back(e);
    ok = g_awLuaOk; bad = g_awLuaBadTop; none = g_awLuaNone; fault = g_awLuaFault; native = g_awNative; cancels = g_awCancels;
    emptyOpen = g_awEmptyOpen; dirty = g_awDirtySnap; targets = g_awTargets; prunes = g_awPrunes; ended = g_awEnded->size();
    ReleaseSRWLockShared(&g_awLock);
    std::sort(sigs.begin(), sigs.end(), [](const Row& x, const Row& y) { return x.s.ms > y.s.ms; });
    FILE* f = open_run_file(L"astar_waste.tsv", L"w");
    if (!f) return;
    double total = 0; for (auto& r : sigs) total += r.s.ms;
    fprintf(f, "# t_s %.1f  astar_waste_probe: cancels %llu (%.1f ms); cancel stacks: Lua ok %llu, innermost not astar_search %llu, no Lua frame %llu, fault %llu, native %llu; "
               "cancel snapshots: empty open heap %llu, heap dirty or h stale %llu; repeat comparisons %llu; ended keys %zu (prunes %llu)\n",
            ms_since_start() / 1000.0, (unsigned long long)cancels, total, (unsigned long long)ok, (unsigned long long)bad, (unsigned long long)none,
            (unsigned long long)fault, (unsigned long long)native, (unsigned long long)emptyOpen, (unsigned long long)dirty, (unsigned long long)targets, ended, (unsigned long long)prunes);
    fprintf(f, "\nsection\tprev_kind\tsince_prev\tclass\tn\tsaved_ms\tfresh_ms\n");
    for (int k = 0; k < AWK_N; k++) for (int d = 0; d < 3; d++) for (int c = 0; c < AW_N; c++) {
        const AwRep& x = rep[k][d][c]; if (!x.n) continue;
        fprintf(f, "repeat\t%s\t%s\t%s\t%llu\t%.1f\t%.1f\n", kAwKindName[k], kAwDtName[d], kAwClassName[c], (unsigned long long)x.n, x.savedMs, x.freshMs);
    }
    fprintf(f, "\nsection\tn\twork_ms\twork_pct\tavg_closed\tavg_age_s\tno_pop\trep_n\trep_exact\trep_exact_ms\trep_int_match\trep_int_match_ms\tsignature (innermost first)\n");
    for (auto& r : sigs) {
        uint64_t rn = 0; for (int c = 0; c < AW_N; c++) rn += r.s.rep[c];
        fprintf(f, "cancel_sig\t%llu\t%.1f\t%.2f\t%.0f\t%.2f\t%llu\t%llu\t%llu\t%.1f\t%llu\t%.1f\t%s\n", (unsigned long long)r.s.n, r.s.ms, total > 0 ? 100.0 * r.s.ms / total : 0.0,
                r.s.n ? (double)r.s.closed / r.s.n : 0.0, r.s.agedN ? r.s.ageMs / r.s.agedN / 1000.0 : 0.0, (unsigned long long)r.s.noPop, (unsigned long long)rn,
                (unsigned long long)r.s.rep[AW_EXACT], r.s.repSaved[AW_EXACT], (unsigned long long)r.s.rep[AW_INT_MATCH], r.s.repSaved[AW_INT_MATCH], r.name.c_str());
    }
    // per action site (aggregated over the per-entity site keys)
    std::unordered_map<std::string, AwSiteRep> byAction;
    for (auto& e : sites) {
        AwSiteRep& t = byAction[e.first];
        for (int k = 0; k < AWK_N; k++) { t.ended[k] += e.second.ended[k]; t.endedMs[k] += e.second.endedMs[k]; t.rep[k] += e.second.rep[k];
                                          t.exact[k] += e.second.exact[k]; t.exactMs[k] += e.second.exactMs[k]; }
    }
    fprintf(f, "\nsection\tkind\tended_n\tended_ms\trepeats\texact\texact_ms\taction\n");
    for (auto& e : byAction) for (int k = 0; k < AWK_N; k++) if (e.second.ended[k] || e.second.rep[k])
        fprintf(f, "site\t%s\t%llu\t%.1f\t%llu\t%llu\t%.1f\t%s\n", kAwKindName[k], (unsigned long long)e.second.ended[k], e.second.endedMs[k],
                (unsigned long long)e.second.rep[k], (unsigned long long)e.second.exact[k], e.second.exactMs[k], e.first.c_str());
    std::sort(twins.begin(), twins.end(), [](const std::pair<std::string, AwTwin>& x, const std::pair<std::string, AwTwin>& y) { return x.second.starts > y.second.starts; });
    fprintf(f, "\nsection\tstarts\tcancelled_n\tcancelled_ms\tsolved_n\tsolved_ms\tcostbound_n\tcostbound_ms\tother_n\tother_ms\tfirst live site -> this site\n");
    for (auto& e : twins) {
        const AwTwin& t = e.second;
        fprintf(f, "twin\t%llu\t%llu\t%.1f\t%llu\t%.1f\t%llu\t%.1f\t%llu\t%.1f\t%s\n", (unsigned long long)t.starts, (unsigned long long)t.n[AWK_CANCEL], t.ms[AWK_CANCEL],
                (unsigned long long)t.n[AWK_SOLVED], t.ms[AWK_SOLVED], (unsigned long long)t.n[AWK_COSTBOUND], t.ms[AWK_COSTBOUND], (unsigned long long)t.n[AWK_N], t.ms[AWK_N], e.first.c_str());
    }
    fclose(f);
}
