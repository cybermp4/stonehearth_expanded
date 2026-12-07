// filter_probe.h - filter_probe=1 (dev, off by default, observe only; shared note filter_cache_cb_plan.md, 2026-11-22).
// Who calls the Lua filter functions behind the perf panel's "filter_cache_cb" (engine perf category 14), how often, at
// what cost, and how often an answer changes. Same calls, same arguments, same results: clocks and counters only.
//
// Sites (decompile, docs: filter_cache_cb_plan.md section 1):
//   0xB87630  invoker of FilterResultCache filters (fast-call, door and BFS FRCs; FilterResultCache::ConsiderEntity
//             0xB88960 calls it on a miss, a move or a player-id change)
//   0xE90A90  invoker of spatial cache / item path finder filters (SpatialCacheFiller::Work 0xB34050: starting entities,
//             changed kind 1 and kind 4)
//   Both take (luabind object* {lua_State* +0, registry ref +8}, shared_ptr<Entity>*), set sim+0x50 = 14 around the
//   Lua call and return the answer in al (nil -> false, boolean -> its value, else true).
//   0xB33BC0  a filler queues {id, 4} for a reconsidered entity (_radiant.sim.reconsider_entities 0x77D950 calls it for
//             every spatial cache x every reconsidered entity).
// Context of a call: the innermost native job (t_jobNow, hk_job) or, outside jobs, the server phase (Lua update =
// fast calls / consider_entity from Lua).
// Output: a hook.log line per minute from the first call (load included), filter_probe.tsv (per filter function x
// context) with every snapshot, summary.txt rows.
#pragma once
#include "filter_req.h"   // filter_req_comp (exact, default on): shares the spatial cache filter invoker hook below

static const Site kSiteFpFrcInvoke = { 0xB87630, {0x48,0x89,0x4C,0x24,0x08,0x53,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57}, 5, "FRC filter invoker" };
static const Site kSiteFpScInvoke  = { 0xE90A90, {0x48,0x8B,0xC4,0x48,0x89,0x50,0x10,0x48,0x89,0x48,0x08,0x53,0x56,0x57,0x41,0x54}, 7, "spatial cache filter invoker" };
static const Site kSiteFpReconsider = { 0xB33BC0, {0x4C,0x8B,0xDC,0x53,0x55,0x56,0x57,0x41,0x54,0x41,0x56,0x41,0x57,0x48,0x83,0xEC}, 5, "filler reconsider push" };

enum { FP_LUA = JB_COUNT, FP_OTHER = JB_COUNT + 1, FP_CTX = JB_COUNT + 2 };
static const char* fp_ctx_name(int c) {
    static const char* jobs[JB_COUNT] = { "astar", "bfs", "itempath", "itemfinder", "itemfilter", "luajob", "fill", "topology", "adjacency" };
    return c < JB_COUNT ? jobs[c] : c == FP_LUA ? "lua_update" : "other";
}
struct FpFn {
    std::string name;
    int inv = 0;                                   // 0 = FRC invoker, 1 = spatial cache / ipf invoker
    uint64_t calls[FP_CTX] = {};
    int64_t ticks[FP_CTX] = {};
    uint64_t trues = 0;
    uint64_t sFirst = 0, sSame = 0, sChanged = 0;  // sampled (1 in 16 entity objects): this filter's previous answer for it
    uint64_t minCalls = 0; int64_t minTicks = 0;   // totals at the last minute line (for "this minute")
};
static SRWLOCK g_fpLock = SRWLOCK_INIT;
static std::unordered_map<uint64_t, FpFn*>* g_fpFns;      // luabind object address -> stats (the object lives in its cache)
static std::unordered_map<uint64_t, uint8_t>* g_fpLast;   // sampled (filter, entity) -> last answer + 1
static gen4_t g_fpFrcOrig, g_fpScOrig, g_fpPushOrig;
static uint64_t g_fpCalls[FP_CTX], g_fpCallsMin[FP_CTX];
static int64_t g_fpTicks[FP_CTX], g_fpTicksMin[FP_CTX];
static uint64_t g_fpPush, g_fpPushMin, g_fpPushSampled, g_fpPushDup, g_fpNamed, g_fpUnnamed;
static int64_t g_fpLastLogMs = -1;
static int g_fpMinute;
typedef void (*fp_lua_rawgeti_t)(lua_State*, int, int);
typedef void (*fp_lua_settop_t)(lua_State*, int);
typedef int (*fp_lua_checkstack_t)(lua_State*, int);
static fp_lua_rawgeti_t g_fpRawgeti;
static fp_lua_settop_t g_fpSettop;
static fp_lua_checkstack_t g_fpCheckstack;
static const size_t kFpLastCap = 2000000;                   // sampled (filter, entity) pairs kept (~80 MB at most)
static uint64_t g_fpLastFull;                               // sampled answers not tracked because the table was full

// The filter's Lua function as "source:linedefined" (pushes it from the registry, lua_getinfo ">S" pops it again).
// Plain C with SEH: the object is read through a raw pointer.
static int fp_name_seh(uint64_t obj, char* out, size_t outLen) {
    out[0] = 0;
    __try {
        lua_State* L = *(lua_State**)obj;
        const int ref = *(const int*)(obj + 8);
        if (!L || !g_fpRawgeti || !g_fpSettop || !g_lcbType || !p_lua_getinfo) return 0;
        if (g_fpCheckstack && !g_fpCheckstack(L, 2)) return 0;
        g_fpRawgeti(L, -10000 /* LUA_REGISTRYINDEX */, ref);
        if (g_lcbType(L, -1) != 6 /* LUA_TFUNCTION */) { g_fpSettop(L, -2); return 0; }
        lua_Debug ar; memset(&ar, 0, sizeof(ar));
        if (!p_lua_getinfo(L, ">S", &ar)) return 0;
        if (ar.what && ar.what[0] == 'C') _snprintf_s(out, outLen, _TRUNCATE, "[C] function");
        else _snprintf_s(out, outLen, _TRUNCATE, "%s:%d", ar.short_src ? ar.short_src : "?", ar.linedefined);
        return 1;
    } __except (EXCEPTION_EXECUTE_HANDLER) { return -1; }
}
static uint64_t fp_entity_ptr_seh(uint64_t sp) { __try { return sp ? *(uint64_t*)sp : 0; } __except (EXCEPTION_EXECUTE_HANDLER) { return 0; } }
// append to a fixed buffer; pos stays inside it when the text is cut (_vsnprintf_s returns -1 then)
static void fp_app(char* buf, size_t size, size_t& pos, const char* fmt, ...) {
    if (pos + 1 >= size) return;
    va_list ap; va_start(ap, fmt);
    const int w = _vsnprintf_s(buf + pos, size - pos, _TRUNCATE, fmt, ap);
    va_end(ap);
    pos = w < 0 ? size - 1 : pos + (size_t)w;
}

static void fp_minute_line(int64_t nowMs) {                // under g_fpLock (exclusive), server thread
    g_fpMinute++;
    char buf[1400]; size_t pos = 0;
    uint64_t allCalls = 0; int64_t allTicks = 0;
    for (int c = 0; c < FP_CTX; c++) { allCalls += g_fpCalls[c] - g_fpCallsMin[c]; allTicks += g_fpTicks[c] - g_fpTicksMin[c]; }
    fp_app(buf, sizeof(buf), pos, "filter_probe minute %d (t %.0f s): %llu filter calls, %.1f ms (%.2f us/call); by context:",
                       g_fpMinute, nowMs / 1000.0, (unsigned long long)allCalls, ticks_to_ms(allTicks), allCalls ? ticks_to_ms(allTicks) * 1000.0 / allCalls : 0.0);
    for (int c = 0; c < FP_CTX; c++) {
        const uint64_t n = g_fpCalls[c] - g_fpCallsMin[c];
        if (!n) continue;
        const int64_t t = g_fpTicks[c] - g_fpTicksMin[c];
        fp_app(buf, sizeof(buf), pos, " %s %llu / %.1f ms;", fp_ctx_name(c), (unsigned long long)n, ticks_to_ms(t));
        g_fpCallsMin[c] = g_fpCalls[c]; g_fpTicksMin[c] = g_fpTicks[c];
    }
    fp_app(buf, sizeof(buf), pos, " reconsider checks queued %llu (same id already pending in that filler: %llu of %llu sampled)",
                       (unsigned long long)(g_fpPush - g_fpPushMin), (unsigned long long)g_fpPushDup, (unsigned long long)g_fpPushSampled);
    g_fpPushMin = g_fpPush;
    // top 3 filters by time this minute
    const FpFn* top[3] = {}; int64_t topT[3] = {};
    for (auto& e : *g_fpFns) {
        FpFn* f = e.second;
        int64_t t = 0; uint64_t n = 0;
        for (int c = 0; c < FP_CTX; c++) { t += f->ticks[c]; n += f->calls[c]; }
        const int64_t dt = t - f->minTicks;
        f->minTicks = t; f->minCalls = n;
        for (int i = 0; i < 3; i++) if (dt > topT[i]) { for (int j = 2; j > i; j--) { top[j] = top[j - 1]; topT[j] = topT[j - 1]; } top[i] = f; topT[i] = dt; break; }
    }
    fp_app(buf, sizeof(buf), pos, "; top this minute:");
    for (int i = 0; i < 3 && top[i]; i++)
        fp_app(buf, sizeof(buf), pos, " %s %.1f ms;", top[i]->name.c_str(), ticks_to_ms(topT[i]));
    logf("%s", buf);
}

template <int INV>
static uint64_t hk_fp_invoke(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    gen4_t orig = INV == 0 ? g_fpFrcOrig : g_fpScOrig;
    if (GetCurrentThreadId() != g_serverTid) return orig(a, b, c, d);
    if (INV == 1 && g_frqMode && frq_try(a, b)) {          // filter_req_comp (filter_req.h): the listed filter's answer is false
        if (g_frqMode == 2) {                              // verify: Lua decides, count disagreements
            const uint64_t r = orig(a, b, c, d);
            g_frqVerifyN++;
            if ((uint8_t)(r & 0xFF) && ++g_frqVerifyBad <= 20)
                logf("filter_req_comp VERIFY: the Lua filter answered true for an entity without the component (%llu)", (unsigned long long)g_frqVerifyBad);
            if ((g_frqVerifyN & 0xFFFF) == 1) frq_tick_log((int64_t)ms_since_start());
            return r;
        }
        g_frqAnswered++;
        if ((g_frqAnswered & 0xFFFF) == 1) frq_tick_log((int64_t)ms_since_start());   // the first, then every 65,536th
        return 0;
    }
    if (!g_feat.filterProbe) return orig(a, b, c, d);
    const int job = t_jobNow;
    const int ctx = job >= 0 && job < JB_COUNT ? job : (g_phaseNow == PH_LUAUPD ? FP_LUA : FP_OTHER);
    LARGE_INTEGER q0; QueryPerformanceCounter(&q0);
    const uint64_t r = orig(a, b, c, d);
    LARGE_INTEGER q1; QueryPerformanceCounter(&q1);
    const int64_t dt = q1.QuadPart - q0.QuadPart;
    const uint8_t ans = (uint8_t)(r & 0xFF) ? 1 : 0;
    const uint64_t ent = fp_entity_ptr_seh(b);
    AcquireSRWLockExclusive(&g_fpLock);
    FpFn*& slot = (*g_fpFns)[a];
    if (!slot) {
        slot = new FpFn();
        slot->inv = INV;
        char nm[220];
        const int ok = fp_name_seh(a, nm, sizeof(nm));
        if (ok > 0) { slot->name = nm; g_fpNamed++; }
        else { char t[64]; sprintf_s(t, "? obj %llX", (unsigned long long)a); slot->name = t; g_fpUnnamed++; }
    }
    FpFn& f = *slot;
    f.calls[ctx]++; f.ticks[ctx] += dt; f.trues += ans;
    g_fpCalls[ctx]++; g_fpTicks[ctx] += dt;
    if (ent && ((ent >> 4) & 15) == 0) {                   // sampled entity objects
        const uint64_t k = a * 1000003ull ^ ent;
        auto it = g_fpLast->find(k);
        if (it == g_fpLast->end()) {
            if (g_fpLast->size() < kFpLastCap) { f.sFirst++; g_fpLast->emplace(k, (uint8_t)(ans + 1)); }
            else g_fpLastFull++;
        } else {
            if (it->second == ans + 1) f.sSame++; else f.sChanged++;
            it->second = (uint8_t)(ans + 1);
        }
    }
    const int64_t nowMs = (int64_t)((q1.QuadPart - g_qpc0.QuadPart) * 1000 / g_qpf.QuadPart);
    if (g_fpLastLogMs < 0) g_fpLastLogMs = nowMs;
    if (nowMs - g_fpLastLogMs >= 60000) { g_fpLastLogMs = nowMs; fp_minute_line(nowMs); }
    ReleaseSRWLockExclusive(&g_fpLock);
    return r;
}
// (the pending scan is bounded: at most 8192 entries before the end of the filler's changed list)
static uint64_t fp_dup_seh(uint64_t filler, int id) {
    __try {
        const uint64_t first = *(uint64_t*)(filler + 0xE8), last = *(uint64_t*)(filler + 0xF0), cur = *(uint64_t*)(filler + 0x100);
        if (!first || last < first) return 0;
        const uint64_t n = (last - first) / 8;
        uint64_t from = cur < n ? cur : n;
        if (n - from > 8192) from = n - 8192;
        for (uint64_t i = from; i < n; i++) { const int* e = (const int*)(first + i * 8); if (e[0] == id && e[1] == 4) return 1; }
        return 0;
    } __except (EXCEPTION_EXECUTE_HANDLER) { return 0; }
}
static uint64_t hk_fp_push(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    if (GetCurrentThreadId() == g_serverTid) {
        AcquireSRWLockExclusive(&g_fpLock);
        const uint64_t n = ++g_fpPush;
        if ((n & 63) == 0) { g_fpPushSampled++; g_fpPushDup += fp_dup_seh(a, (int)(uint32_t)b); }   // before this push
        ReleaseSRWLockExclusive(&g_fpLock);
    }
    return g_fpPushOrig(a, b, c, d);
}

template <class InstTo>
static void fp_install(InstTo&& instTo) {
    const bool probe = g_feat.filterProbe;
    if (!probe && g_feat.filterReqComp <= 0) return;
    HMODULE lua = GetModuleHandleW(L"lua-5.1.5.dll");
    if (g_feat.filterReqComp > 0 && frq_init(lua, g_engBase)) g_frqMode = g_feat.filterReqComp >= 2 ? 2 : 1;
    if (probe) {
        g_fpRawgeti = lua ? (fp_lua_rawgeti_t)GetProcAddress(lua, "lua_rawgeti") : nullptr;
        g_fpSettop = lua ? (fp_lua_settop_t)GetProcAddress(lua, "lua_settop") : nullptr;
        g_fpCheckstack = lua ? (fp_lua_checkstack_t)GetProcAddress(lua, "lua_checkstack") : nullptr;
        if (!g_lcbType && lua) g_lcbType = (sp_lua_type_t)GetProcAddress(lua, "lua_type");
        g_fpFns = new std::unordered_map<uint64_t, FpFn*>();
        g_fpLast = new std::unordered_map<uint64_t, uint8_t>();
        g_fpFrcOrig = (gen4_t)instTo(kSiteFpFrcInvoke, (void*)hk_fp_invoke<0>, (void**)&g_fpFrcOrig);
    }
    if (probe || g_frqMode) g_fpScOrig = (gen4_t)instTo(kSiteFpScInvoke, (void*)hk_fp_invoke<1>, (void**)&g_fpScOrig);
    if (!g_fpScOrig) g_frqMode = 0;
    if (probe) {
        g_fpPushOrig = (gen4_t)instTo(kSiteFpReconsider, (void*)hk_fp_push, (void**)&g_fpPushOrig);
        logf("filter_probe (observe only): FRC filter invoker %s, spatial cache filter invoker %s, reconsider push %s; names %s",
             g_fpFrcOrig ? "ON" : "OFF (hook failed)", g_fpScOrig ? "ON" : "OFF (hook failed)", g_fpPushOrig ? "ON" : "OFF (hook failed)",
             g_fpRawgeti && g_fpSettop && g_lcbType && p_lua_getinfo ? "from the Lua functions" : "unavailable (addresses only)");
    }
    if (g_feat.filterReqComp > 0)
        logf("filter_req_comp: %s", g_frqMode == 2 ? "VERIFY (listed filters run in Lua and are compared)" : g_frqMode == 1
             ? "ON (listed filters answered here for entities without their component; stonehearth_expanded_ace PATCH 76 lists them)"
             : g_frqHints ? "OFF (spatial cache filter invoker hook failed)" : "OFF (see above)");
}

static void fp_dump() {                                    // filter_probe.tsv, written with every snapshot
    if (!g_fpFns) return;
    FILE* f = open_run_file(L"filter_probe.tsv", L"w");
    if (!f) return;
    fprintf(f, "filter\tinvoker\tcontext\tcalls\tms\tus_per_call\ttrue_pct\tsampled_first\tsampled_same\tsampled_changed\n");
    AcquireSRWLockShared(&g_fpLock);
    for (auto& e : *g_fpFns) {
        const FpFn& x = *e.second;
        uint64_t all = 0; for (int c = 0; c < FP_CTX; c++) all += x.calls[c];
        for (int c = 0; c < FP_CTX; c++) {
            if (!x.calls[c]) continue;
            fprintf(f, "%s\t%s\t%s\t%llu\t%.2f\t%.2f\t%.1f\t%llu\t%llu\t%llu\n", x.name.c_str(), x.inv ? "spatial/ipf" : "frc", fp_ctx_name(c),
                    (unsigned long long)x.calls[c], ticks_to_ms(x.ticks[c]), ticks_to_ms(x.ticks[c]) * 1000.0 / x.calls[c],
                    all ? 100.0 * x.trues / all : 0.0, (unsigned long long)x.sFirst, (unsigned long long)x.sSame, (unsigned long long)x.sChanged);
        }
    }
    ReleaseSRWLockShared(&g_fpLock);
    fclose(f);
}
static void fp_summary(FILE* f) {
    frq_summary(f);
    if (!g_fpFns) return;
    AcquireSRWLockShared(&g_fpLock);
    uint64_t calls = 0; int64_t ticks = 0;
    for (int c = 0; c < FP_CTX; c++) {
        calls += g_fpCalls[c]; ticks += g_fpTicks[c];
        if (g_fpCalls[c]) fprintf(f, "filter_probe_%s\t%llu\t%.1f\n", fp_ctx_name(c), (unsigned long long)g_fpCalls[c], ticks_to_ms(g_fpTicks[c]));
    }
    fprintf(f, "filter_probe_calls\t%llu\nfilter_probe_ms\t%.1f\nfilter_probe_filters\t%zu\nfilter_probe_unnamed\t%llu\n",
            (unsigned long long)calls, ticks_to_ms(ticks), g_fpFns->size(), (unsigned long long)g_fpUnnamed);
    fprintf(f, "filter_probe_reconsider_checks_queued\t%llu\nfilter_probe_reconsider_dup_sampled\t%llu/%llu\nfilter_probe_answer_table_full\t%llu\n",
            (unsigned long long)g_fpPush, (unsigned long long)g_fpPushDup, (unsigned long long)g_fpPushSampled, (unsigned long long)g_fpLastFull);
    ReleaseSRWLockShared(&g_fpLock);
}
