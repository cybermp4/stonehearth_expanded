// churn_probe.h - two observe-only probes (docs\ai_churn.md), both off by default. Included by stonehearth_expanded.cpp after
// install_hook() / patch_iat(); nothing here changes engine state.
//
// churn_probe=1  AI re-think churn in the engine's execution frames (radiant::lua::ai, execution_frame.cpp):
//   RestartThinking 0x103A7E0 (frame, route, reason): calls and time (self = without nested restarts; incl.) per
//                   (frame activity, reason). frame +0x40 = activity name (const char*), reason = a string literal.
//   CanBeBetter     0x1029810 (frame, route, &unit, x) -> bool: the priority cull. While a frame runs an active unit
//                   (frame +0x98) a candidate may (keep) think(ing) only if its action's static MAX utility (action
//                   vfunc +0x18) is above the active unit's action's static MIN utility (+0x10); frame flag +0x318 skips
//                   the test. Counted per (caller, frame activity, candidate action) with the class of every pass:
//                     overlap        candidate max <= active max: it would be culled if the active unit's range were
//                                    one number (its max)
//                     below_current  (subset of overlap) candidate max <= the active unit's CURRENT utility: it can
//                                    only ever win if the active unit's utility drops
//                     clear          candidate max > active max
//   IsBetter        0x102C830 (frame, route, &unit, x) -> bool: a ready candidate vs the active unit by CURRENT
//                   utility (unit +0x24 + unit +0x100, clamped 0..1, = 0xF63FC0). Counted per (caller, frame activity,
//                   candidate) and by the class of that unit's last cull pass (none / overlap / below_current / clear).
//   SlowStart       0x101FB20 and StartThinkingOnPotentiallyBetterUnits 0x1059F00: calls per frame activity.
//   unit +0x80 = its action (shared_ptr raw pointer); action vfunc +0x40 (self, out8, route) -> out8 = name (char*).
//   Callers are told apart by the return address (function ranges from docs\re_symbols.tsv).
// remote_probe=1 server -> client data encoding:
//   lua::DataObject::SaveValue 0xE24630 mode 2 (streaming; hk_dobj_save): when the object is dirty (+0x98) it
//   re-encodes the DataStore's whole Lua data into its cache (+0x60). Per DataStore controller name: encodes, time,
//   encoded bytes (ByteSizeLong of the cache, vtable +0x58), max, and how many had the same size as that object's
//   previous encode (a necessary condition for "nothing changed"; a pointer, not proof). DataObject = DataStore +0x138,
//   controller name = DataStore +0xB8 (std::string); checked by the DataStore vtable seen at modify.
//   DataStore modify 0xAB7290 (ds): every Lua mark_changed / modify ends here. Per controller name and per Lua call
//   site (innermost two Lua frames; the lua_State comes from luabind's lua_gettop, IAT hook).
// Output every minute (snapshot thread): churn_ai.tsv / remote_probe.tsv, cumulative since start, with game ticks;
// a copy per minute (churn_ai_mNNN.tsv / remote_probe_mNNN.tsv) so a measure window can be differenced.
#pragma once

namespace chp {
static volatile bool g_on;                                 // g_rpOn + rp_after_save are declared above hk_dobj_save
static SRWLOCK g_lock = SRWLOCK_INIT;
struct K3 { uint64_t a, b; uint32_t c; bool operator==(const K3& o) const { return a == o.a && b == o.b && c == o.c; } };
struct K3H { size_t operator()(const K3& k) const { return std::hash<uint64_t>()((k.a * 0x9E3779B97F4A7C15ull) ^ (k.b * 0xC2B2AE3D27D4EB4Full) ^ k.c); } };

// ---- callers (return address inside one of these engine functions)
struct Caller { uint32_t rva, size; const char* name; };
static const Caller kCallers[] = {
    { 0x1012590, 5027, "new_action" },                     { 0x1059F00, 6746, "start_thinking_on_potentially_better" },
    { 0x1061200, 10505, "stop_non_active_units" },          { 0x1065E60, 8622, "stop_thinking_from_started" },
    { 0x101FB20, 3047, "slow_starting_unit" },              { 0x103A7E0, 21946, "restart_thinking" },
    { 0x106FE20, 6245, "unit_ready_from_ready" },           { 0x1071CC0, 10103, "unit_ready_from_running" },
    { 0x1074E40, 7209, "unit_ready_from_started" },         { 0x1077D80, 6508, "unit_ready_from_thinking" },
    { 0x10581D0, 5958, "start_thinking_from_stopped" },
};
static const int kNCallers = sizeof(kCallers) / sizeof(kCallers[0]);
static uint32_t caller_of(uint64_t ret) {
    const uint64_t r = ret - g_engBase;
    for (int i = 0; i < kNCallers; i++) if (r >= kCallers[i].rva && r < (uint64_t)kCallers[i].rva + kCallers[i].size) return (uint32_t)i;
    return (uint32_t)kNCallers;                            // "other"
}
static const char* caller_name(uint32_t i) { return i < (uint32_t)kNCallers ? kCallers[i].name : "other"; }

// ---- RestartThinking
struct RtAgg { uint64_t n = 0, nested = 0; int64_t selfTicks = 0, inclTicks = 0, maxTicks = 0; };
static std::unordered_map<K3, RtAgg, K3H>* g_rt;            // (activity, reason, 0)
static thread_local int64_t t_rtChild;                     // time of nested restarts inside the running one
static thread_local int t_rtDepth;
static gen4_t g_rtOrig;
static const char* frame_activity_seh(uint64_t frame) {
    __try { return *(const char**)(frame + 0x40); } __except (EXCEPTION_EXECUTE_HANDLER) { return nullptr; }
}
static uint64_t hk_restart(uint64_t frame, uint64_t route, uint64_t reason, uint64_t d) {
    const char* act = frame_activity_seh(frame);           // before the call (the frame may go away inside it)
    LARGE_INTEGER t0; QueryPerformanceCounter(&t0);
    const int64_t childBefore = t_rtChild; t_rtChild = 0; t_rtDepth++;
    const uint64_t r = g_rtOrig(frame, route, reason, d);
    LARGE_INTEGER t1; QueryPerformanceCounter(&t1);
    const int64_t dt = t1.QuadPart - t0.QuadPart, self = dt - t_rtChild;
    t_rtDepth--; t_rtChild = childBefore + dt;
    AcquireSRWLockExclusive(&g_lock);
    RtAgg& a = (*g_rt)[K3{ (uint64_t)act, reason, 0 }];
    a.n++; if (t_rtDepth > 0) a.nested++;
    a.inclTicks += dt; a.selfTicks += self > 0 ? self : 0; if (dt > a.maxTicks) a.maxTicks = dt;
    ReleaseSRWLockExclusive(&g_lock);
    return r;
}

// ---- unit / action reads (all guarded; the getters are the ones the engine calls at the same place)
typedef float (*util_fn_t)(uint64_t self, uint64_t route);
typedef uint64_t* (*name_fn_t)(uint64_t self, uint64_t* out, uint64_t route);
static const char* action_name_seh(uint64_t unit, uint64_t route) {
    __try {
        const uint64_t act = *(const uint64_t*)(unit + 0x80);
        if (!act) return nullptr;
        uint64_t out = 0;
        const uint64_t* r = ((name_fn_t)(*(uint64_t**)act)[8])(act, &out, route);
        return r ? *(const char**)r : nullptr;
    } __except (EXCEPTION_EXECUTE_HANDLER) { return nullptr; }
}
static bool action_range_seh(uint64_t unit, uint64_t route, float& mn, float& mx) {
    __try {
        const uint64_t act = *(const uint64_t*)(unit + 0x80);
        if (!act) return false;
        uint64_t* vt = *(uint64_t**)act;
        mn = ((util_fn_t)vt[2])(act, route);
        mx = ((util_fn_t)vt[3])(act, route);
        return true;
    } __except (EXCEPTION_EXECUTE_HANDLER) { return false; }
}
static bool unit_utility_seh(uint64_t unit, float& u) {    // = 0xF63FC0
    __try {
        float v = *(const float*)(unit + 0x100) + *(const float*)(unit + 0x24);
        u = v <= 0.0f ? 0.0f : (v < 1.0f ? v : 1.0f);
        return true;
    } __except (EXCEPTION_EXECUTE_HANDLER) { return false; }
}
struct FrameRead { uint64_t active = 0; uint8_t flag = 0; bool ok = false; };
static FrameRead frame_read_seh(uint64_t frame) {
    FrameRead f;
    __try { f.active = *(const uint64_t*)(frame + 0x98); f.flag = *(const uint8_t*)(frame + 0x318); f.ok = true; }
    __except (EXCEPTION_EXECUTE_HANDLER) { f.ok = false; }
    return f;
}
static uint64_t unit_of_seh(uint64_t sp) { __try { return sp ? *(const uint64_t*)sp : 0; } __except (EXCEPTION_EXECUTE_HANDLER) { return 0; } }

// ---- CanBeBetter
enum { CLS_NONE, CLS_OVERLAP, CLS_BELOW, CLS_CLEAR, CLS_N };     // class of a "may be better" pass (CLS_NONE: no comparison)
static const char* const kCcName[CLS_N] = { "none", "overlap", "below_current", "clear" };
struct CullAgg { uint64_t calls = 0, may = 0, cannot = 0, noActive = 0, isActive = 0, frameFlag = 0, readFail = 0, mayBy[CLS_N] = {};
                 double sumCandMax = 0, sumActMin = 0, sumActMax = 0, sumActCur = 0; uint64_t nCompared = 0;
                 uint64_t mismatch = 0; };   // compared passes where the engine's answer != (candidate max > active min)
static std::unordered_map<K3, CullAgg, K3H>* g_cull;        // (activity, candidate name, caller)
static std::unordered_map<uint64_t, uint8_t>* g_unitCls;    // unit -> class of its last cull pass (CC_*), 0xFF = culled
static gen4_t g_cullOrig;
static uint64_t hk_cull(uint64_t frame, uint64_t route, uint64_t sp, uint64_t d) {
    const uint32_t caller = caller_of((uint64_t)_ReturnAddress());
    const FrameRead f = frame_read_seh(frame);
    const uint64_t unit = unit_of_seh(sp);
    float cmn = 0, cmx = 0, amn = 0, amx = 0, acur = 0;
    int kind = 0;                                          // 0 compared, 1 no active, 2 is active, 3 frame flag, 4 read fail
    if (!f.ok || !unit) kind = 4;
    else if (!f.active) kind = 1;
    else if (unit == f.active) kind = 2;
    else if (f.flag) kind = 3;
    else if (!action_range_seh(unit, route, cmn, cmx) || !action_range_seh(f.active, route, amn, amx) || !unit_utility_seh(f.active, acur)) kind = 4;
    const char* act = frame_activity_seh(frame);
    const char* nm = unit ? action_name_seh(unit, route) : nullptr;
    const uint64_t r = g_cullOrig(frame, route, sp, d);
    const bool may = (uint8_t)r != 0;
    int cls = CLS_NONE;
    if (kind == 0 && may) cls = cmx > amx ? CLS_CLEAR : (cmx <= acur ? CLS_BELOW : CLS_OVERLAP);
    AcquireSRWLockExclusive(&g_lock);
    CullAgg& a = (*g_cull)[K3{ (uint64_t)act, (uint64_t)nm, caller }];
    a.calls++;
    if (may) a.may++; else a.cannot++;
    if (kind == 1) a.noActive++; else if (kind == 2) a.isActive++; else if (kind == 3) a.frameFlag++; else if (kind == 4) a.readFail++;
    if (kind == 0) { a.nCompared++; a.sumCandMax += cmx; a.sumActMin += amn; a.sumActMax += amx; a.sumActCur += acur;
                     if (may != (cmx > amn)) a.mismatch++; }
    if (may) a.mayBy[cls]++;
    if (unit) {
        if (g_unitCls->size() > 400000) g_unitCls->clear();
        (*g_unitCls)[unit] = may ? (uint8_t)cls : (uint8_t)0xFF;
    }
    ReleaseSRWLockExclusive(&g_lock);
    return r;
}

// ---- IsBetter
struct BetAgg { uint64_t calls = 0, better = 0, notBetter = 0, noActive = 0, isActive = 0, frameFlag = 0, readFail = 0;
                uint64_t byCls[CLS_N + 1][2] = {};   // [class of the unit's last cull pass, CLS_N = never passed][not better, better]
                double sumCand = 0, sumAct = 0; uint64_t nCompared = 0;
                uint64_t mismatch = 0; };          // compared calls where the engine's answer != (candidate util > active util)
static std::unordered_map<K3, BetAgg, K3H>* g_bet;
static gen4_t g_betOrig;
static uint64_t hk_better(uint64_t frame, uint64_t route, uint64_t sp, uint64_t d) {
    const uint32_t caller = caller_of((uint64_t)_ReturnAddress());
    const FrameRead f = frame_read_seh(frame);
    const uint64_t unit = unit_of_seh(sp);
    float cu = 0, au = 0;
    int kind = 0;
    if (!f.ok || !unit) kind = 4;
    else if (!f.active) kind = 1;
    else if (unit == f.active) kind = 2;
    else if (f.flag) kind = 3;
    else if (!unit_utility_seh(unit, cu) || !unit_utility_seh(f.active, au)) kind = 4;
    const char* act = frame_activity_seh(frame);
    const char* nm = unit ? action_name_seh(unit, route) : nullptr;
    const uint64_t r = g_betOrig(frame, route, sp, d);
    const bool better = (uint8_t)r != 0;
    AcquireSRWLockExclusive(&g_lock);
    BetAgg& a = (*g_bet)[K3{ (uint64_t)act, (uint64_t)nm, caller }];
    a.calls++;
    if (better) a.better++; else a.notBetter++;
    if (kind == 1) a.noActive++; else if (kind == 2) a.isActive++; else if (kind == 3) a.frameFlag++; else if (kind == 4) a.readFail++;
    if (kind == 0) {
        a.nCompared++; a.sumCand += cu; a.sumAct += au;
        if (better != (cu > au)) a.mismatch++;
        int cls = CLS_N;
        auto it = g_unitCls->find(unit);
        if (it != g_unitCls->end() && it->second < CLS_N) cls = it->second;
        a.byCls[cls][better ? 1 : 0]++;
    }
    ReleaseSRWLockExclusive(&g_lock);
    return r;
}

// ---- SlowStart / StartThinkingOnPotentiallyBetterUnits: calls per frame activity
static std::unordered_map<K3, uint64_t, K3H>* g_frameCalls;   // (activity, which, 0)
static gen4_t g_slowOrig, g_sobOrig;
static void count_frame_call(uint64_t frame, uint64_t which) {
    const char* act = frame_activity_seh(frame);
    AcquireSRWLockExclusive(&g_lock);
    (*g_frameCalls)[K3{ (uint64_t)act, which, 0 }]++;
    ReleaseSRWLockExclusive(&g_lock);
}
static uint64_t hk_slow(uint64_t frame, uint64_t b, uint64_t c, uint64_t d) { count_frame_call(frame, 1); return g_slowOrig(frame, b, c, d); }
static uint64_t hk_sob(uint64_t frame, uint64_t b, uint64_t c, uint64_t d) { count_frame_call(frame, 2); return g_sobOrig(frame, b, c, d); }

// ---- remote_probe
static const uint32_t kDsDataObjectOff = 0x138, kDsCtrlNameOff = 0xB8;
static volatile uint64_t g_dsVtbl;                          // DataStore vtable, learned at the first modify
static volatile LONG64 g_dsVtblMismatch;
struct NameKey { uint64_t h; char s[72]; };
static void ctrl_name_seh(uint64_t ds, NameKey& k) {        // std::string at ds + 0xB8 (MSVC layout: ptr/SSO, size +0x10, cap +0x18)
    k.s[0] = 0; k.h = 0;
    __try {
        const uint64_t str = ds + kDsCtrlNameOff;
        size_t n = *(const size_t*)(str + 0x10), cap = *(const size_t*)(str + 0x18);
        const char* p = cap > 15 ? *(const char* const*)str : (const char*)str;
        if (n > sizeof(k.s) - 1) n = sizeof(k.s) - 1;
        for (size_t i = 0; i < n; i++) { char c = p[i]; k.s[i] = (c >= 32 && c < 127 && c != '\t') ? c : '?'; }
        k.s[n] = 0;
    } __except (EXCEPTION_EXECUTE_HANDLER) { strcpy_s(k.s, "?"); }
    if (!k.s[0]) strcpy_s(k.s, "(no controller)");
    uint64_t h = 1469598103934665603ull; for (const char* c = k.s; *c; c++) { h ^= (uint8_t)*c; h *= 1099511628211ull; } k.h = h;
}
struct EncAgg { std::string name; uint64_t encodes = 0, copies = 0, sameSize = 0, bytes = 0, maxBytes = 0, modifies = 0, objects = 0, hashed = 0, sameBytes = 0; int64_t ticks = 0, maxTicks = 0; };
static std::unordered_map<uint64_t, EncAgg>* g_enc;          // controller-name hash -> aggregate
static std::unordered_map<uint64_t, uint64_t>* g_objLast;    // DataObject -> bytes of its previous encode
static std::unordered_map<uint64_t, uint64_t>* g_objHash;    // DataObject -> content hash of its previous encode (net_probe)
static bool (*g_rpHash)(uint64_t cacheMsg, uint64_t* h);     // net_probe: hash of an encode's serialized bytes (null = off)
struct SiteAgg { uint64_t n = 0; std::string ctrl; };
static std::unordered_map<std::string, SiteAgg>* g_sites;    // "ctrl | file:line < file:line" -> modifies
static uint64_t g_rpNotDs, g_rpNoLua, g_rpSites;
typedef int (*cp_gettop_t)(lua_State*);
static cp_gettop_t p_gettopOrig;
static thread_local lua_State* t_L;
static int hk_gettop(lua_State* L) { t_L = L; return p_gettopOrig(L); }
static int rp_lua_site_seh(lua_State* L, char* out, size_t outLen) {   // innermost two Lua frames "file:line < file:line"
    __try {
        lua_Debug ar; size_t pos = 0; int frames = 0; out[0] = 0;
        for (int level = 0; level < 12 && frames < 2; level++) {
            memset(&ar, 0, sizeof(ar));
            if (!p_lua_getstack(L, level, &ar)) break;
            if (!p_lua_getinfo(L, "Sl", &ar)) continue;
            if (!ar.what || (ar.what[0] != 'L' && ar.what[0] != 'm') || ar.currentline <= 0) continue;
            const char* src = ar.short_src;
            const char* b = strrchr(src, '/'); b = b ? b + 1 : src;
            const bool ace = strstr(src, "stonehearth_ace") != nullptr;
            int w = _snprintf_s(out + pos, outLen - pos, _TRUNCATE, "%s%s%s:%d", frames ? " < " : "", ace ? "ace:" : "", b, ar.currentline);
            if (w < 0) break;
            pos += (size_t)w; frames++;
        }
        return frames;
    } __except (EXCEPTION_EXECUTE_HANDLER) { out[0] = 0; return -1; }
}
static gen4_t g_modifyOrig;
static uint64_t ds_vtbl_seh(uint64_t ds);
static uint64_t hk_modify(uint64_t ds, uint64_t b, uint64_t c, uint64_t d) {
    if (GetCurrentThreadId() == g_serverTid) {
        const uint64_t vt = ds_vtbl_seh(ds);
        if (!g_dsVtbl && vt) g_dsVtbl = vt;
        else if (vt != g_dsVtbl) InterlockedIncrement64(&g_dsVtblMismatch);
        NameKey k; ctrl_name_seh(ds, k);
        char site[200] = "";
        lua_State* L = t_L;
        const int fr = L ? rp_lua_site_seh(L, site, sizeof(site)) : 0;
        AcquireSRWLockExclusive(&g_lock);
        EncAgg& e = (*g_enc)[k.h]; if (e.name.empty()) e.name = k.s;
        e.modifies++;
        if (fr > 0) {
            std::string key = std::string(k.s) + "\t" + site;
            if (g_sites->size() < 50000 || g_sites->count(key)) (*g_sites)[key].n++;
            g_rpSites++;
        } else g_rpNoLua++;
        ReleaseSRWLockExclusive(&g_lock);
    }
    return g_modifyOrig(ds, b, c, d);
}
typedef uint64_t (*bytesize_fn_t)(void*);
static uint64_t cache_bytes_seh(uint64_t self) {
    __try { void* m = (void*)(self + 0x60); return ((bytesize_fn_t)(*(void***)m)[11])(m); } __except (EXCEPTION_EXECUTE_HANDLER) { return 0; }
}
static uint64_t ds_vtbl_seh(uint64_t ds) { __try { return *(const uint64_t*)ds; } __except (EXCEPTION_EXECUTE_HANDLER) { return 0; } }
// called by hk_dobj_save for mode 2, right after the engine call and BEFORE a dobj_cache_drop drop
static void rp_after_save(uint64_t self, bool dirty, int64_t dt) {
    if (GetCurrentThreadId() != g_serverTid) return;
    const uint64_t ds = self - kDsDataObjectOff;
    NameKey k;
    if (g_dsVtbl && ds_vtbl_seh(ds) == g_dsVtbl) ctrl_name_seh(ds, k);
    else { strcpy_s(k.s, "<not a DataStore>"); uint64_t h = 1469598103934665603ull; for (const char* c = k.s; *c; c++) { h ^= (uint8_t)*c; h *= 1099511628211ull; } k.h = h; }
    const uint64_t bytes = dirty ? cache_bytes_seh(self) : 0;
    uint64_t h = 0;
    const bool hashed = dirty && g_rpHash && g_rpHash(self + 0x60, &h);   // net_probe: outside the lock (it serializes)
    AcquireSRWLockExclusive(&g_lock);
    EncAgg& e = (*g_enc)[k.h]; if (e.name.empty()) e.name = k.s;
    if (dirty) {
        e.encodes++; e.ticks += dt; if (dt > e.maxTicks) e.maxTicks = dt;
        e.bytes += bytes; if (bytes > e.maxBytes) e.maxBytes = bytes;
        if (g_objLast->size() > 600000) g_objLast->clear();
        auto it = g_objLast->find(self);
        if (it == g_objLast->end()) { e.objects++; (*g_objLast)[self] = bytes; }
        else { if (it->second == bytes) e.sameSize++; it->second = bytes; }
        if (hashed) {                                      // identical bytes to this object's previous encode
            e.hashed++;
            if (g_objHash->size() > 600000) g_objHash->clear();
            auto ih = g_objHash->find(self);
            if (ih == g_objHash->end()) (*g_objHash)[self] = h;
            else { if (ih->second == h) e.sameBytes++; ih->second = h; }
        }
    } else e.copies++;
    if (k.s[0] == '<') g_rpNotDs++;
    ReleaseSRWLockExclusive(&g_lock);
}

// ---- output
static uint64_t game_ticks_now() { return g_phase.gameTicks; }  // torn read harmless (diagnostic)
static void dump_ai(FILE* f) {
    std::vector<std::pair<K3, RtAgg>> rt; std::vector<std::pair<K3, CullAgg>> cu; std::vector<std::pair<K3, BetAgg>> be;
    std::vector<std::pair<K3, uint64_t>> fc;
    AcquireSRWLockShared(&g_lock);
    for (auto& e : *g_rt) rt.push_back(e);
    for (auto& e : *g_cull) cu.push_back(e);
    for (auto& e : *g_bet) be.push_back(e);
    for (auto& e : *g_frameCalls) fc.push_back(e);
    ReleaseSRWLockShared(&g_lock);
    const double qms = 1000.0 / (double)g_qpf.QuadPart;
    char a[96], b[160];
    fprintf(f, "# t_s %.1f game_ticks %llu churn_probe\n", ms_since_start() / 1000.0, (unsigned long long)game_ticks_now());
    std::sort(rt.begin(), rt.end(), [](auto& x, auto& y) { return x.second.selfTicks > y.second.selfTicks; });
    fprintf(f, "\nsection\tn\tnested\tself_ms\tincl_ms\tmax_ms\tactivity\treason\n");
    for (auto& e : rt) {
        copy_cstr_seh((const char*)e.first.a, a, sizeof(a)); copy_cstr_seh((const char*)e.first.b, b, sizeof(b));
        fprintf(f, "restart\t%llu\t%llu\t%.1f\t%.1f\t%.2f\t%s\t%s\n", (unsigned long long)e.second.n, (unsigned long long)e.second.nested,
                e.second.selfTicks * qms, e.second.inclTicks * qms, e.second.maxTicks * qms, a, b);
    }
    std::sort(cu.begin(), cu.end(), [](auto& x, auto& y) { return x.second.calls > y.second.calls; });
    fprintf(f, "\nsection\tcalls\tmay\tcannot\tno_active\tis_active\tframe_flag\tread_fail\tmay_overlap\tmay_below_current\tmay_clear\tmismatch\tavg_cand_max\tavg_active_min\tavg_active_max\tavg_active_cur\tcaller\tactivity\tcandidate\n");
    for (auto& e : cu) {
        const CullAgg& x = e.second; const double n = x.nCompared ? (double)x.nCompared : 1.0;
        copy_cstr_seh((const char*)e.first.a, a, sizeof(a)); copy_cstr_seh((const char*)e.first.b, b, sizeof(b));
        fprintf(f, "cull\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%.3f\t%.3f\t%.3f\t%.3f\t%s\t%s\t%s\n",
                (unsigned long long)x.calls, (unsigned long long)x.may, (unsigned long long)x.cannot, (unsigned long long)x.noActive,
                (unsigned long long)x.isActive, (unsigned long long)x.frameFlag, (unsigned long long)x.readFail,
                (unsigned long long)x.mayBy[CLS_OVERLAP], (unsigned long long)x.mayBy[CLS_BELOW], (unsigned long long)x.mayBy[CLS_CLEAR], (unsigned long long)x.mismatch,
                x.sumCandMax / n, x.sumActMin / n, x.sumActMax / n, x.sumActCur / n, caller_name(e.first.c), a, b);
    }
    std::sort(be.begin(), be.end(), [](auto& x, auto& y) { return x.second.calls > y.second.calls; });
    fprintf(f, "\nsection\tcalls\tbetter\tnot_better\tno_active\tis_active\tframe_flag\tread_fail\tmismatch\tavg_cand_util\tavg_active_util");
    for (int c = 0; c <= CLS_N; c++) fprintf(f, "\t%s_not\t%s_better", c < CLS_N ? kCcName[c] : "never_passed", c < CLS_N ? kCcName[c] : "never_passed");
    fprintf(f, "\tcaller\tactivity\tcandidate\n");
    for (auto& e : be) {
        const BetAgg& x = e.second; const double n = x.nCompared ? (double)x.nCompared : 1.0;
        copy_cstr_seh((const char*)e.first.a, a, sizeof(a)); copy_cstr_seh((const char*)e.first.b, b, sizeof(b));
        fprintf(f, "better\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%.3f\t%.3f", (unsigned long long)x.calls, (unsigned long long)x.better,
                (unsigned long long)x.notBetter, (unsigned long long)x.noActive, (unsigned long long)x.isActive, (unsigned long long)x.frameFlag,
                (unsigned long long)x.readFail, (unsigned long long)x.mismatch, x.sumCand / n, x.sumAct / n);
        for (int c = 0; c <= CLS_N; c++) fprintf(f, "\t%llu\t%llu", (unsigned long long)x.byCls[c][0], (unsigned long long)x.byCls[c][1]);
        fprintf(f, "\t%s\t%s\t%s\n", caller_name(e.first.c), a, b);
    }
    fprintf(f, "\nsection\tcalls\twhich\tactivity\n");
    for (auto& e : fc) {
        copy_cstr_seh((const char*)e.first.a, a, sizeof(a));
        fprintf(f, "frame_call\t%llu\t%s\t%s\n", (unsigned long long)e.second, e.first.b == 1 ? "slow_starting_unit" : "start_thinking_on_potentially_better", a);
    }
}
static void dump_remote(FILE* f) {
    std::vector<EncAgg> enc; std::vector<std::pair<std::string, SiteAgg>> sites; uint64_t notDs, noLua, nSites;
    AcquireSRWLockShared(&g_lock);
    for (auto& e : *g_enc) enc.push_back(e.second);
    for (auto& e : *g_sites) sites.push_back(e);
    notDs = g_rpNotDs; noLua = g_rpNoLua; nSites = g_rpSites;
    ReleaseSRWLockShared(&g_lock);
    const double qms = 1000.0 / (double)g_qpf.QuadPart;
    uint64_t encN = 0, bytes = 0, mods = 0; double ms = 0;
    for (auto& e : enc) { encN += e.encodes; bytes += e.bytes; mods += e.modifies; ms += e.ticks * qms; }
    fprintf(f, "# t_s %.1f game_ticks %llu remote_probe: encodes %llu (%.1f ms, %.1f MB), modifies %llu (Lua site %llu, no Lua frame %llu), "
               "encodes of non-DataStore objects %llu, DataStore vtable %s (mismatches %lld)\n",
            ms_since_start() / 1000.0, (unsigned long long)game_ticks_now(), (unsigned long long)encN, ms, bytes / 1048576.0,
            (unsigned long long)mods, (unsigned long long)nSites, (unsigned long long)noLua, (unsigned long long)notDs,
            g_dsVtbl ? "learned" : "not seen", (long long)g_dsVtblMismatch);
    std::sort(enc.begin(), enc.end(), [](const EncAgg& x, const EncAgg& y) { return x.ticks > y.ticks; });
    fprintf(f, "\nsection\tencodes\tencode_ms\tbytes\tmax_bytes\tsame_size\tobjects\tmodifies\tcopies_not_dirty\tmax_ms\tcontroller\thashed\tsame_bytes\n");
    for (auto& e : enc)
        fprintf(f, "ctrl\t%llu\t%.1f\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%.2f\t%s\t%llu\t%llu\n", (unsigned long long)e.encodes, e.ticks * qms,
                (unsigned long long)e.bytes, (unsigned long long)e.maxBytes, (unsigned long long)e.sameSize, (unsigned long long)e.objects,
                (unsigned long long)e.modifies, (unsigned long long)e.copies, e.maxTicks * qms, e.name.c_str(),
                (unsigned long long)e.hashed, (unsigned long long)e.sameBytes);
    std::sort(sites.begin(), sites.end(), [](auto& x, auto& y) { return x.second.n > y.second.n; });
    fprintf(f, "\nsection\tmodifies\tcontroller\tsite (innermost first)\n");
    for (size_t i = 0; i < sites.size() && i < 3000; i++) fprintf(f, "site\t%llu\t%s\n", (unsigned long long)sites[i].second.n, sites[i].first.c_str());
}
static void dump() {                                       // snapshot thread, every minute
    static unsigned minute = 0; minute++;
    if (g_on) {
        if (FILE* f = open_run_file(L"churn_ai.tsv", L"w")) { dump_ai(f); fclose(f); }
        wchar_t nm[64]; swprintf_s(nm, L"churn_ai_m%03u.tsv", minute);
        if (FILE* f = open_run_file(nm, L"w")) { dump_ai(f); fclose(f); }
    }
    if (g_rpOn) {
        if (FILE* f = open_run_file(L"remote_probe.tsv", L"w")) { dump_remote(f); fclose(f); }
        wchar_t nm[64]; swprintf_s(nm, L"remote_probe_m%03u.tsv", minute);
        if (FILE* f = open_run_file(nm, L"w")) { dump_remote(f); fclose(f); }
    }
}

static const Site kSiteRestart = { 0x103A7E0, {0x4C,0x89,0x44,0x24,0x18,0x48,0x89,0x54,0x24,0x10,0x48,0x89,0x4C,0x24,0x08,0x55}, 5, "ExecutionFrame::RestartThinking" };
static const Site kSiteCull    = { 0x1029810, {0x48,0x8B,0xC4,0x4C,0x89,0x40,0x18,0x48,0x89,0x50,0x10,0x48,0x89,0x48,0x08,0x55}, 7, "ExecutionFrame::CanUnitBeBetter" };
static const Site kSiteBetter  = { 0x102C830, {0x48,0x8B,0xC4,0x4C,0x89,0x40,0x18,0x48,0x89,0x50,0x10,0x48,0x89,0x48,0x08,0x55}, 7, "ExecutionFrame::IsUnitBetter" };
static const Site kSiteSlow    = { 0x101FB20, {0x48,0x89,0x54,0x24,0x10,0x48,0x89,0x4C,0x24,0x08,0x55,0x53,0x56,0x57,0x41,0x54}, 5, "ExecutionFrame::SlowStartUnit" };
static const Site kSiteSob     = { 0x1059F00, {0x48,0x89,0x54,0x24,0x10,0x48,0x89,0x4C,0x24,0x08,0x55,0x53,0x56,0x57,0x41,0x54}, 5, "ExecutionFrame::StartThinkingOnPotentiallyBetter" };
static const Site kSiteModify  = { 0xAB7290, {0x48,0x89,0x4C,0x24,0x08,0x55,0x53,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41}, 5, "DataStore::modify(lambda)" };
}   // namespace chp
