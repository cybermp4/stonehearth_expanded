// flush_probe.h - measurement only (1.1 B.2): what the client's buffered trace flush spends per server batch.
//
//   flush_probe=1   client-thread flushes of TracerBufferedWrapper::flush 0x4CBEE0 timed per call site (end update
//                   0x21B6E0 -> return 0x21C10A, remove objects 0x22F550 -> return 0x22F807, other), with rounds, modified /
//                   destroyed objects, and inside them: the UI trace router's on-changed lambda 0x1117EF0 (JSON build +
//                   notify), Horde's lazy updateNodes 0x127DA40, and the top-level luabind pcalls 0x10D6240 (Lua trace
//                   callbacks) by callee -> summary.txt flp_*, flush_lua.tsv; client top-level Lua calls outside flushes
//                   (frame-start callbacks, input, timers, call replies) by callee -> flp_outside_lua, client_lua.tsv
//
// RE: internal RE notes b2_end_update_re.md (the "client render" tracer Client+0x4A0 serves categories 2-5: C++
// renderers, the UI router and every client Lua trace). The flush / round / pcall hooks are server_phases.h's (taps for
// non-server threads); the UI and updateNodes hooks are ours. Times are inclusive: updateNodes can run inside a UI or
// Lua call, so the three shares can overlap; "rest" = flush - UI - Lua (C++ renderers, Horde outside those, overhead).

namespace fprobe {

static const Site kSiteUi = { 0x1117EF0, {0x40,0x55,0x53,0x56,0x57,0x41,0x56,0x41,0x57,0x48,0x8B,0xEC,0x48,0x83,0xEC,0x78}, 5,
                              "UI trace router on-changed (flush_probe)" };
static const Site kSiteNodes = { 0x127DA40, {0x40,0x57,0x48,0x83,0xEC,0x40,0x48,0xC7,0x44,0x24,0x20,0xFE,0xFF,0xFF,0xFF,0x48}, 6,
                                 "Horde updateNodes (flush_probe)" };
static gen4_t g_uiOrig, g_nodesOrig;
static uint8_t* g_eng;

enum FSite { FS_END, FS_REMOVE, FS_OTHER, FS_N };
static const char* const kSiteName[FS_N] = { "end_update", "remove_objects", "other" };
struct Agg { uint64_t flushes, rounds, modified, destroyed, uiCalls, nodesCalls, luaCalls; int64_t ticks, maxTicks, uiTicks, nodesTicks, luaTicks; };
static Agg g_agg[FS_N];
static std::vector<float>* g_ms[FS_N];                       // per flush (cap 50,000 each)
static std::unordered_map<uint64_t, LcbAgg>* g_lua;           // callee key -> calls / ticks inside client flushes
static std::unordered_map<uint64_t, LcbAgg>* g_luaOut;        // the same for client top-level Lua calls OUTSIDE flushes (frame start, input, timers, ...)
static uint64_t g_outCalls; static int64_t g_outTicks;
static SRWLOCK g_lock = SRWLOCK_INIT;
static uint64_t g_nested, g_noFn;
static thread_local int t_depth, t_site, t_pcDepth;

static uint64_t flush_tap(uint64_t a, uint64_t b, uint64_t c, uint64_t d, void* ret) {
    if (t_depth) { g_nested++; return g_tfOrig(a, b, c, d); }   // a flush inside a flush: counted in the outer one
    const uint64_t rva = (uint64_t)ret - (uint64_t)g_eng;
    const int s = rva == 0x21C10A ? FS_END : (rva == 0x22F807 ? FS_REMOVE : FS_OTHER);
    t_depth = 1; t_site = s;
    LARGE_INTEGER q0; QueryPerformanceCounter(&q0);
    const uint64_t r = g_tfOrig(a, b, c, d);
    LARGE_INTEGER q1; QueryPerformanceCounter(&q1);
    t_depth = 0;
    const int64_t dt = q1.QuadPart - q0.QuadPart;
    AcquireSRWLockExclusive(&g_lock);
    Agg& g = g_agg[s];
    g.flushes++; g.ticks += dt; if (dt > g.maxTicks) g.maxTicks = dt;
    if (g_ms[s]->size() < 50000) g_ms[s]->push_back((float)(dt * 1000.0 / (double)g_qpf.QuadPart));
    ReleaseSRWLockExclusive(&g_lock);
    return r;
}
static uint64_t round_tap(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    if (!t_depth) return g_trOrig(a, b, c, d);
    uint64_t mod = 0, des = 0;
    __try { mod = b ? *(uint64_t*)(b + 0x18) : 0; des = c ? (*(uint64_t*)(c + 8) - *(uint64_t*)c) / 4 : 0; } __except (EXCEPTION_EXECUTE_HANDLER) {}
    Agg& g = g_agg[t_site];
    g.rounds++; g.modified += mod; g.destroyed += des;
    return g_trOrig(a, b, c, d);
}
static uint64_t pcall_tap(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    if (t_pcDepth) return pcall_inner(a, b, c, d);
    const bool inFlush = t_depth != 0;
    std::unordered_map<uint64_t, LcbAgg>* map = inFlush ? g_lua : g_luaOut;
    lua_State* L = (lua_State*)a;
    uint64_t key = 0;
    int idx = 0;
    if (g_lcbGettop && g_lcbType && g_lcbTopointer) {
        idx = g_lcbGettop(L) - (int)(uint32_t)b;
        if (idx >= 1 && g_lcbType(L, idx) == 6) { const uint8_t* cl = (const uint8_t*)g_lcbTopointer(L, idx); key = cl ? *(const uint64_t*)(cl + 0x20) : 0; }
    }
    LcbAgg* agg = nullptr;
    if (key) {
        AcquireSRWLockExclusive(&g_lock);
        auto it = map->find(key);
        if (it == map->end()) { LcbAgg& n = (*map)[key]; if (g_lcbPushvalue && p_lua_getinfo) lcb_name(L, idx, key, n); else n.name = "?"; it = map->find(key); }
        agg = &it->second;                                    // element pointers survive rehashing
        ReleaseSRWLockExclusive(&g_lock);
    } else g_noFn++;
    t_pcDepth = 1;
    LARGE_INTEGER q0; QueryPerformanceCounter(&q0);
    const uint64_t r = pcall_inner(a, b, c, d);
    LARGE_INTEGER q1; QueryPerformanceCounter(&q1);
    t_pcDepth = 0;
    const int64_t dt = q1.QuadPart - q0.QuadPart;
    if (inFlush) { Agg& g = g_agg[t_site]; g.luaCalls++; g.luaTicks += dt; } else { g_outCalls++; g_outTicks += dt; }
    if (agg) {
        AcquireSRWLockExclusive(&g_lock);
        agg->calls++; agg->ticks += dt; if (dt > agg->maxTicks) agg->maxTicks = dt;
        ReleaseSRWLockExclusive(&g_lock);
    }
    return r;
}
static uint64_t hk_ui(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    if (!t_depth) return g_uiOrig(a, b, c, d);
    LARGE_INTEGER q0; QueryPerformanceCounter(&q0);
    const uint64_t r = g_uiOrig(a, b, c, d);
    LARGE_INTEGER q1; QueryPerformanceCounter(&q1);
    Agg& g = g_agg[t_site];
    g.uiCalls++; g.uiTicks += q1.QuadPart - q0.QuadPart;
    return r;
}
static uint64_t hk_nodes(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    if (!t_depth) return g_nodesOrig(a, b, c, d);
    LARGE_INTEGER q0; QueryPerformanceCounter(&q0);
    const uint64_t r = g_nodesOrig(a, b, c, d);
    LARGE_INTEGER q1; QueryPerformanceCounter(&q1);
    Agg& g = g_agg[t_site];
    g.nodesCalls++; g.nodesTicks += q1.QuadPart - q0.QuadPart;
    return r;
}

static double pct(std::vector<float> v, double p) {
    if (v.empty()) return 0;
    std::sort(v.begin(), v.end());
    return v[(size_t)((v.size() - 1) * p)];
}
// top 200 callees by total time
static void write_tsv(const wchar_t* name, std::vector<std::pair<std::string, LcbAgg>>& v, double qms) {
    std::sort(v.begin(), v.end(), [](const auto& x, const auto& y) { return x.second.ticks > y.second.ticks; });
    FILE* t = open_run_file(name, L"w");
    if (!t) return;
    fprintf(t, "callee\tcalls\ttotal_ms\tavg_us\tmax_ms\n");
    for (size_t i = 0; i < v.size() && i < 200; i++) {
        const LcbAgg& x = v[i].second;
        fprintf(t, "%s\t%llu\t%.2f\t%.1f\t%.3f\n", v[i].first.c_str(), (unsigned long long)x.calls, x.ticks * qms,
                x.calls ? x.ticks * qms * 1000.0 / x.calls : 0.0, x.maxTicks * qms);
    }
    fclose(t);
}
static void summary(FILE* f) {
    if (!g_feat.flushProbe) return;
    const double qms = 1000.0 / (double)g_qpf.QuadPart;
    Agg a[FS_N]; std::vector<float> ms[FS_N];
    std::vector<std::pair<std::string, LcbAgg>> lua, out;
    AcquireSRWLockShared(&g_lock);
    memcpy(a, g_agg, sizeof(a));
    for (int s = 0; s < FS_N; s++) ms[s] = *g_ms[s];
    for (auto& kv : *g_lua) lua.push_back({kv.second.name, kv.second});
    for (auto& kv : *g_luaOut) out.push_back({kv.second.name, kv.second});
    const uint64_t outCalls = g_outCalls; const int64_t outTicks = g_outTicks;
    ReleaseSRWLockShared(&g_lock);
    fprintf(f, "flp_active\t%d\nflp_ui_hook\t%d\nflp_nodes_hook\t%d\nflp_nested_flushes\t%llu\nflp_pcalls_no_fn\t%llu\n", g_tfOrig && g_trOrig ? 1 : 0,
            g_uiOrig ? 1 : 0, g_nodesOrig ? 1 : 0, (unsigned long long)g_nested, (unsigned long long)g_noFn);
    for (int s = 0; s < FS_N; s++) {
        const Agg& g = a[s]; const char* n = kSiteName[s];
        const double tot = g.ticks * qms, ui = g.uiTicks * qms, lu = g.luaTicks * qms;
        fprintf(f, "flp_%s\tflushes %llu\tms %.1f\tavg_ms %.3f\tp50_ms %.3f\tp90_ms %.3f\tp99_ms %.3f\tmax_ms %.2f\trounds %llu\tmodified %llu\tdestroyed %llu\n", n,
                (unsigned long long)g.flushes, tot, g.flushes ? tot / g.flushes : 0.0, pct(ms[s], 0.5), pct(ms[s], 0.9), pct(ms[s], 0.99), g.maxTicks * qms,
                (unsigned long long)g.rounds, (unsigned long long)g.modified, (unsigned long long)g.destroyed);
        fprintf(f, "flp_%s_split\tui_calls %llu\tui_ms %.1f\tlua_calls %llu\tlua_ms %.1f\tnodes_calls %llu\tnodes_ms %.1f\trest_ms %.1f\n", n,
                (unsigned long long)g.uiCalls, ui, (unsigned long long)g.luaCalls, lu, (unsigned long long)g.nodesCalls, g.nodesTicks * qms, tot - ui - lu);
    }
    fprintf(f, "flp_outside_lua\tcalls %llu\tms %.1f\n", (unsigned long long)outCalls, outTicks * qms);
    write_tsv(L"flush_lua.tsv", lua, qms);
    write_tsv(L"client_lua.tsv", out, qms);
}
static void install(uint8_t* eng) {
    g_eng = eng;
    for (int s = 0; s < FS_N; s++) g_ms[s] = new std::vector<float>();
    g_lua = new std::unordered_map<uint64_t, LcbAgg>();
    g_luaOut = new std::unordered_map<uint64_t, LcbAgg>();
    HMODULE lua = GetModuleHandleW(L"lua-5.1.5.dll");
    if (lua) {
        if (!g_lcbGettop) g_lcbGettop = (sp_lua_gettop_t)GetProcAddress(lua, "lua_gettop");
        if (!g_lcbTopointer) g_lcbTopointer = (sp_lua_topointer_t)GetProcAddress(lua, "lua_topointer");
        if (!g_lcbPushvalue) g_lcbPushvalue = (sp_lua_pushvalue_t)GetProcAddress(lua, "lua_pushvalue");
        if (!g_lcbType) g_lcbType = (sp_lua_type_t)GetProcAddress(lua, "lua_type");
    }
    install_hook(eng + kSiteUi.rva, kSiteUi.expect, kSiteUi.stolen, (void*)hk_ui, kSiteUi.name, (void**)&g_uiOrig);
    install_hook(eng + kSiteNodes.rva, kSiteNodes.expect, kSiteNodes.stolen, (void*)hk_nodes, kSiteNodes.name, (void**)&g_nodesOrig);
    g_fpFlushTap = flush_tap; g_fpRoundTap = round_tap;
    if (g_lcbPcallOrig) g_fpPcallTap = pcall_tap;
    logf("flush_probe: %s (client trace flushes by site; UI router %s, updateNodes %s, Lua pcalls %s)", g_tfOrig && g_trOrig ? "ON" : "OFF (flush hooks missing)",
         g_uiOrig ? "timed" : "NOT hooked", g_nodesOrig ? "timed" : "NOT hooked", g_lcbPcallOrig ? "timed" : "NOT hooked (pcall hook missing)");
}

}  // namespace fprobe

static void flp_summary(FILE* f) { fprobe::summary(f); }
