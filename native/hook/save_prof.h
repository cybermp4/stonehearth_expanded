// save_prof.h - save profiler (save_prof=1, off by default). Observe only: nothing in the engine changes.
// Where a save's time goes (docs\save_time.md). Simulation::Save 0x77F200 ("Starting save." ... "Saved.") runs on the
// server thread, inside the messages phase:
//   1. pre:   the Lua event radiant:save (0xC74750; stonehearth's build undo manager clears its undo stack),
//   2. gc:    ScriptHost full GC 0xC5DB90 (lua_gc(LUA_GCCOLLECT); restarts / re-suspends the collector around it),
//   3. mid:   save folder path, save id check,
//   4. dm::Store::Save 0x40FD40 -> server_state.bin: open (_O_WRONLY|_O_CREAT|_O_TRUNC|_O_BINARY) + Protocol::Store
//      header ("open"), 0x40FF20 an Update message listing every object id + type ("index"), 0x410BE0 sorted ids, per
//      object Object::SaveObject 0x432D90 (mode 1) into one reused Protocol::Object, ByteSize, varint size + serialize
//      into a CodedOutputStream over FileOutputStream ("objects"; 8 KB CopyingOutputStreamAdaptor ->
//      CopyingFileOutputStream::Write 0x13C8990 -> _write), then flush + _close ("close"),
//   5. post + meta: Simulation::WriteServerMetadata 0x780670 -> server_metadata.json.
// Per save: each step's time, per object type: count + time inside SaveObject, file writes: calls, bytes, time.
// With native_prof>=2 also the server thread's native stacks during the save, tagged with the step ->
// save_stacks_<n>.tsv (folded, root first) + per-function self / incl. Results: save_prof.tsv + hook.log.
// save_gc_lazy=1 (needs our lua-5.1.5.dll with radiant_fullgc_lazy): the save's full GC ends after the finalizers; its last
// sweep (memory only) is left to the incremental collector (lgc.c luaC_fullgc, docs\save_time.md section 5). GC timing
// only: the same objects die before the store is written. 2 = every other save (odd = lazy) for a same-run comparison.
namespace svp {
static const Site kSiteSave      = { 0x77F200, {0x40,0x55,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57,0x48,0x8D,0xAC,0x24}, 6, "Simulation::Save" };
static const Site kSiteFullGc    = { 0xC5DB90, {0x40,0x55,0x56,0x57,0x41,0x56,0x41,0x57,0x48,0x8B,0xEC,0x48,0x83,0xEC,0x70,0x48}, 6, "ScriptHost::FullGC" };
static const Site kSiteStoreSave = { 0x40FD40, {0x4C,0x8B,0xDC,0x57,0x48,0x81,0xEC,0xD0,0x00,0x00,0x00,0x49,0xC7,0x43,0xA0,0xFE}, 11, "dm::Store::Save" };
static const Site kSiteStoreIdx  = { 0x40FF20, {0x48,0x89,0x54,0x24,0x10,0x55,0x53,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41}, 5, "dm::Store::SaveIndex" };
static const Site kSiteStoreObjs = { 0x410BE0, {0x48,0x8B,0xC4,0x41,0x54,0x41,0x56,0x41,0x57,0x48,0x83,0xEC,0x60,0x48,0xC7,0x40}, 5, "dm::Store::SaveObjects" };
static const Site kSiteSaveObj   = { 0x432D90, {0x48,0x89,0x5C,0x24,0x08,0x48,0x89,0x74,0x24,0x10,0x57,0x48,0x83,0xEC,0x20,0x8B}, 5, "dm::Object::SaveObject" };
static const Site kSiteMeta      = { 0x780670, {0x48,0x89,0x54,0x24,0x10,0x55,0x53,0x57,0x48,0x8D,0xAC,0x24,0x30,0xFF,0xFF,0xFF}, 5, "Simulation::WriteServerMetadata" };
static const Site kSiteFileWrite = { 0x13C8990, {0x40,0x57,0x41,0x54,0x41,0x56,0x41,0x57,0x48,0x81,0xEC,0x88,0x00,0x00,0x00,0x48}, 6, "CopyingFileOutputStream::Write" };

enum Step { S_NONE, S_PRE, S_GC, S_MID, S_OPEN, S_INDEX, S_OBJS, S_CLOSE, S_POST, S_META, S_END, S_N };
static const char* const kStepName[S_N] = { "none", "pre_event", "full_gc", "mid", "open", "index", "objects", "flush_close", "post", "metadata", "end" };
enum Sub { U_SELF, U_SAVEOBJ, U_WRITE };                   // inside "objects": writer itself (ByteSize + serialize), SaveObject, file write
static const int kTypes = 64;

static gen4_t g_saveOrig, g_gcOrig, g_storeOrig, g_idxOrig, g_objsOrig, g_saveObjOrig, g_metaOrig, g_writeOrig;
static volatile LONG g_active, g_seq;                      // g_active: a save is running on the server thread
static DWORD g_tid;
typedef int (*fullgc_lazy_t)(int);                       // lua-5.1.5.dll radiant_fullgc_lazy (save_gc_lazy)
static fullgc_lazy_t g_setLazy; static int g_lazyMode; static bool g_lazyThis, g_prof;
static int64_t g_t[S_N + 1];                               // QPC at each step's start ([S_N] = save end)
static int64_t g_stepTicks[S_N];
static uint64_t g_objN[kTypes], g_typeN[kTypes];
static int64_t g_typeTicks[kTypes];
static uint64_t g_writeN, g_writeBytes; static int64_t g_writeTicks, g_writeMax;
static uint64_t g_writeNObjs; static int64_t g_writeTicksObjs;   // the part of the writes made inside "objects"
struct VtAgg { uint64_t vt; uint64_t n; int64_t ticks; int type; };   // per C++ class (vtable) inside SaveObject
static const int kVt = 512; static VtAgg g_vt[kVt]; static uint64_t g_vtOverflow;
// Does the full GC change what is saved? dm store objects (id set at store+0x10F0 / +0x10F8: spp groups of 0x18 B, u8
// count at +0x10, the set 0x410BE0 saves) at save start / before / after the GC; Lua heap (global_State+0x80 totalbytes)
// and collector state (+0x2A: 0 pause, 1 propagate, 2 sweepstring, 3 sweep, 4 finalize) before / after the GC.
static uint64_t g_store; static int64_t g_objsStart, g_objsPreGc, g_objsPostGc; static int64_t g_heapPre, g_heapPost; static int g_gcStatePre = -1, g_gcStatePost = -1;
static int64_t store_objs() {
    if (!g_store) return -1;
    __try {
        uint64_t gb = *(uint64_t*)(g_store + 0x10F0), ge = *(uint64_t*)(g_store + 0x10F8);
        if (!gb || ge < gb || (ge - gb) / 0x18 > 50000000) return -2;
        int64_t n = 0; for (uint64_t g = gb; g < ge; g += 0x18) n += *(uint8_t*)(g + 0x10);
        return n;
    } __except (1) { return -3; }
}
static void lua_heap(uint64_t host, int64_t* bytes, int* state) {
    __try { uint64_t L = *(uint64_t*)host, G = *(uint64_t*)(L + 0x20); *bytes = (int64_t)*(uint64_t*)(G + 0x80); *state = *(uint8_t*)(G + 0x2A); }
    __except (1) { *bytes = -1; *state = -1; }
}
static int g_step;
static inline int64_t now() { LARGE_INTEGER t; QueryPerformanceCounter(&t); return t.QuadPart; }
static void set_step(int s) {                              // server thread only
    const int64_t t = now();
    if (g_step != S_NONE) g_stepTicks[g_step] += t - g_t[g_step];
    g_step = s; g_t[s] = t;
    g_svpA = s == S_NONE ? 0 : ((g_seq & 0xFFFF) << 8) | (s << 4) | U_SELF;
}
static inline void set_sub(int u) { g_svpA = (g_svpA & ~0xF) | u; }

static uint64_t hk_write(uint64_t self, uint64_t buf, uint64_t size, uint64_t a4) {
    if (!g_active || GetCurrentThreadId() != g_tid) return g_writeOrig(self, buf, size, a4);
    const LONG prev = g_svpA; set_sub(U_WRITE);
    const int64_t t0 = now();
    const uint64_t r = g_writeOrig(self, buf, size, a4);
    const int64_t d = now() - t0;
    g_svpA = prev;
    g_writeN++; g_writeBytes += (uint32_t)size; g_writeTicks += d; if (d > g_writeMax) g_writeMax = d;
    if (g_step == S_OBJS) { g_writeNObjs++; g_writeTicksObjs += d; }
    return r;
}
static uint64_t hk_save_obj(uint64_t obj, uint64_t mode, uint64_t msg, uint64_t a4) {
    if (!g_active || g_step != S_OBJS || GetCurrentThreadId() != g_tid) return g_saveObjOrig(obj, mode, msg, a4);
    const LONG prev = g_svpA; set_sub(U_SAVEOBJ);
    const int64_t t0 = now();
    const uint64_t r = g_saveObjOrig(obj, mode, msg, a4);
    const int64_t d = now() - t0;
    g_svpA = prev;
    int ty = 0;
    __try { ty = *(int32_t*)(msg + 0x28); } __except (1) { ty = kTypes - 1; }   // Protocol::Object type field, set by SaveObject
    if (ty < 0 || ty >= kTypes) ty = kTypes - 1;
    g_typeN[ty]++; g_typeTicks[ty] += d;
    uint64_t vt = 0; __try { vt = *(uint64_t*)obj; } __except (1) { vt = 0; }
    for (uint32_t i = (uint32_t)((vt >> 4) * 2654435761u) & (kVt - 1), k = 0;; i = (i + 1) & (kVt - 1), k++) {
        if (k == kVt) { g_vtOverflow++; break; }
        if (g_vt[i].vt == vt || !g_vt[i].n) { g_vt[i].vt = vt; g_vt[i].n++; g_vt[i].ticks += d; g_vt[i].type = ty; break; }
    }
    return r;
}
static uint64_t hk_objs(uint64_t store, uint64_t cos, uint64_t a3, uint64_t a4) {
    if (!g_active || GetCurrentThreadId() != g_tid) return g_objsOrig(store, cos, a3, a4);
    set_step(S_OBJS);
    const uint64_t r = g_objsOrig(store, cos, a3, a4);
    set_step(S_CLOSE);
    return r;
}
static uint64_t hk_idx(uint64_t store, uint64_t cos, uint64_t a3, uint64_t a4) {
    if (!g_active || GetCurrentThreadId() != g_tid) return g_idxOrig(store, cos, a3, a4);
    set_step(S_INDEX);
    const uint64_t r = g_idxOrig(store, cos, a3, a4);
    set_step(S_OPEN);                                      // back in Store::Save until the object writer starts
    return r;
}
static uint64_t hk_store(uint64_t store, uint64_t path, uint64_t err, uint64_t a4) {
    if (!g_active || GetCurrentThreadId() != g_tid) return g_storeOrig(store, path, err, a4);
    set_step(S_OPEN);
    const uint64_t r = g_storeOrig(store, path, err, a4);
    set_step(S_POST);
    return r;
}
static uint64_t hk_gc(uint64_t host, uint64_t a2, uint64_t a3, uint64_t a4) {
    if (!g_active || GetCurrentThreadId() != g_tid) return g_gcOrig(host, a2, a3, a4);
    g_objsPreGc = store_objs(); lua_heap(host, &g_heapPre, &g_gcStatePre);
    set_step(S_GC);
    const int oldLazy = g_lazyThis ? g_setLazy(1) : 0;
    const uint64_t r = g_gcOrig(host, a2, a3, a4);
    if (g_lazyThis) g_setLazy(oldLazy);
    set_step(S_MID);
    g_objsPostGc = store_objs(); lua_heap(host, &g_heapPost, &g_gcStatePost);
    return r;
}
static uint64_t hk_meta(uint64_t sim, uint64_t path, uint64_t a3, uint64_t a4) {
    if (!g_active || GetCurrentThreadId() != g_tid) return g_metaOrig(sim, path, a3, a4);
    set_step(S_META);
    const uint64_t r = g_metaOrig(sim, path, a3, a4);
    set_step(S_END);
    return r;
}
static void report(double totalMs, uint64_t ok);
static uint64_t hk_save(uint64_t sim, uint64_t saveId, uint64_t a3, uint64_t a4) {
    if (g_active) return g_saveOrig(sim, saveId, a3, a4); // nested (never seen): the outer call is timed
    g_tid = GetCurrentThreadId();
    memset(g_stepTicks, 0, sizeof g_stepTicks); memset(g_typeN, 0, sizeof g_typeN); memset(g_typeTicks, 0, sizeof g_typeTicks);
    g_writeN = g_writeBytes = 0; g_writeTicks = g_writeMax = 0; g_writeNObjs = 0; g_writeTicksObjs = 0; memset(g_vt, 0, sizeof g_vt); g_vtOverflow = 0;
    g_step = S_NONE;
    __try { g_store = *(uint64_t*)sim; } __except (1) { g_store = 0; }
    g_objsStart = store_objs(); g_objsPreGc = g_objsPostGc = -1; g_heapPre = g_heapPost = -1; g_gcStatePre = g_gcStatePost = -1;
    InterlockedIncrement(&g_seq);
    g_lazyThis = g_setLazy && (g_lazyMode == 1 || (g_lazyMode == 2 && (g_seq & 1)));
    const int64_t t0 = now();
    g_active = 1;
    set_step(S_PRE);
    const uint64_t r = g_saveOrig(sim, saveId, a3, a4);
    set_step(S_NONE);
    g_active = 0;
    const int64_t t1 = now();
    report((t1 - t0) * 1000.0 / g_qpf.QuadPart, r & 0xFF);
    return r;
}

static void report(double totalMs, uint64_t ok) {
    const double qms = 1000.0 / (double)g_qpf.QuadPart;
    char steps[512]; int k = 0;
    for (int s = S_PRE; s < S_N; s++)
        if (g_stepTicks[s]) k += _snprintf_s(steps + k, sizeof steps - k, _TRUNCATE, "%s%s %.1f", k ? ", " : "", kStepName[s], g_stepTicks[s] * qms);
    uint64_t objN = 0; int64_t objTicks = 0;
    for (int t = 0; t < kTypes; t++) { objN += g_typeN[t]; objTicks += g_typeTicks[t]; }
    logf("save_prof #%ld: %.1f ms (%s%s) [%s]; objects %llu, SaveObject %.1f ms; file writes %llu (%.1f MB) %.1f ms (max %.2f ms), %.1f ms of them inside objects",
         (long)g_seq, totalMs, ok ? "saved" : "FAILED", g_lazyThis ? ", gc lazy" : "", steps, (unsigned long long)objN, objTicks * qms, (unsigned long long)g_writeN,
         g_writeBytes / 1048576.0, g_writeTicks * qms, g_writeMax * qms, g_writeTicksObjs * qms);
    logf("save_prof #%ld: store objects %lld at start, %lld before the full GC, %lld after (GC removed %lld); Lua heap %.1f -> %.1f MB, collector state %d -> %d",
         (long)g_seq, (long long)g_objsStart, (long long)g_objsPreGc, (long long)g_objsPostGc, (long long)(g_objsPreGc - g_objsPostGc),
         g_heapPre / 1048576.0, g_heapPost / 1048576.0, g_gcStatePre, g_gcStatePost);
    FILE* f = open_run_file(L"save_prof.tsv", L"a");
    if (!f) return;
    SYSTEMTIME st; GetLocalTime(&st);
    fprintf(f, "# save %ld at %02d:%02d:%02d, %.1f ms, %s%s\nsave\tstep\tms\n", (long)g_seq, st.wHour, st.wMinute, st.wSecond, totalMs, ok ? "saved" : "FAILED", g_lazyThis ? ", gc lazy (save_gc_lazy)" : "");
    for (int s = S_PRE; s < S_N; s++) fprintf(f, "%ld\t%s\t%.2f\n", (long)g_seq, kStepName[s], g_stepTicks[s] * qms);
    fprintf(f, "%ld\tobjects.saveobject\t%.2f\n%ld\tobjects.file_write\t%.2f\n%ld\tobjects.serialize_rest\t%.2f\n", (long)g_seq, objTicks * qms,
            (long)g_seq, g_writeTicksObjs * qms, (long)g_seq, (g_stepTicks[S_OBJS] - objTicks - g_writeTicksObjs) * qms);
    fprintf(f, "%ld\tfile_writes\tcalls %llu, bytes %llu, %.2f ms, max %.3f ms\n", (long)g_seq, (unsigned long long)g_writeN,
            (unsigned long long)g_writeBytes, g_writeTicks * qms, g_writeMax * qms);
    fprintf(f, "%ld\tstore_objects\tstart %lld, before gc %lld, after gc %lld\n%ld\tlua_heap_mb\tbefore gc %.1f, after gc %.1f, gc state %d -> %d\n",
            (long)g_seq, (long long)g_objsStart, (long long)g_objsPreGc, (long long)g_objsPostGc, (long)g_seq, g_heapPre / 1048576.0, g_heapPost / 1048576.0,
            g_gcStatePre, g_gcStatePost);
    fprintf(f, "save\ttype\tobjects\tms\tus_per_object\n");
    for (int t = 0; t < kTypes; t++)
        if (g_typeN[t]) fprintf(f, "%ld\t%d\t%llu\t%.2f\t%.2f\n", (long)g_seq, t, (unsigned long long)g_typeN[t], g_typeTicks[t] * qms,
                                g_typeTicks[t] * qms * 1000.0 / g_typeN[t]);
    std::vector<VtAgg> vv; for (int i = 0; i < kVt; i++) if (g_vt[i].n) vv.push_back(g_vt[i]);
    std::sort(vv.begin(), vv.end(), [](const VtAgg& a, const VtAgg& b) { return a.ticks > b.ticks; });
    fprintf(f, "save\tclass\ttype\tvtable_rva\tobjects\tms\tus_per_object\n");
    for (const VtAgg& a : vv) {
        char nm[256] = "?"; if (a.vt) rtti_name_seh((uintptr_t)a.vt, g_engBase, nm, sizeof nm);
        fprintf(f, "%ld\t%s\t%d\t%llX\t%llu\t%.2f\t%.2f\n", (long)g_seq, nm, a.type, (unsigned long long)(a.vt ? a.vt - g_engBase : 0),
                (unsigned long long)a.n, a.ticks * qms, a.ticks * qms * 1000.0 / a.n);
    }
    if (g_vtOverflow) fprintf(f, "%ld\tvtable table full\t%llu objects not split\n", (long)g_seq, (unsigned long long)g_vtOverflow);
    fprintf(f, "\n");
    fclose(f);
}

// ---- native stacks during the save (sampler thread; native_prof>=2). tagA = g_svpA read while the server thread was
//      frozen: (save seq << 8) | (step << 4) | sub, 0 = no save running.
struct StackAgg { NpProf prof; std::unordered_map<std::string, uint64_t> folded; uint64_t perStep[S_N][3] = {}; LONG seq = 0; uint64_t n = 0; };
static StackAgg* g_agg;
static void dump_stacks(StackAgg& a) {
    wchar_t name[64]; swprintf_s(name, L"save_stacks_%ld.tsv", (long)a.seq);
    FILE* f = open_run_file(name, L"w");
    if (f) {
        fprintf(f, "# save %ld: %llu samples (~1 ms each) on the server thread\n# step\tsub\tsamples\n", (long)a.seq, (unsigned long long)a.n);
        static const char* const kSub[3] = { "self", "saveobject", "file_write" };
        for (int s = 0; s < S_N; s++) for (int u = 0; u < 3; u++)
            if (a.perStep[s][u]) fprintf(f, "# %s\t%s\t%llu\n", kStepName[s], kSub[u], (unsigned long long)a.perStep[s][u]);
        std::vector<std::pair<std::string, uint64_t>> v(a.folded.begin(), a.folded.end());
        std::sort(v.begin(), v.end(), [](const std::pair<std::string, uint64_t>& x, const std::pair<std::string, uint64_t>& y) { return x.second > y.second; });
        fprintf(f, "\nfolded\tsamples\tstack (step/sub first, then root -> leaf, module:RVA)\n");
        for (size_t i = 0; i < v.size() && i < 3000; i++) fprintf(f, "folded\t%llu\t%s\n", (unsigned long long)v[i].second, v[i].first.c_str());
        fprintf(f, "\n");
        a.prof.dump(f, "save_");
        fclose(f);
    }
    logf("save_prof #%ld: %llu stack samples -> %ls", (long)a.seq, (unsigned long long)a.n, name);
}
static void sample(const NpFrame* fr, int n, LONG tagA) {
    if (!g_agg) g_agg = new StackAgg();
    StackAgg& a = *g_agg;
    const LONG seq = tagA >> 8;
    if (a.n && (tagA == 0 || seq != a.seq)) { dump_stacks(a); delete g_agg; g_agg = new StackAgg(); }
    if (tagA == 0 || n <= 0) return;
    StackAgg& b = *g_agg;
    b.seq = seq; b.n++;
    const int s = (tagA >> 4) & 0xF, u = tagA & 0xF;
    if (s < S_N && u < 3) b.perStep[s][u]++;
    b.prof.add(fr, n);
    static const char* const kSub[3] = { "self", "saveobject", "file_write" };
    std::string key = std::string(s < S_N ? kStepName[s] : "?") + "/" + (u < 3 ? kSub[u] : "?");
    char buf[48];
    for (int i = n - 1; i >= 0; i--) {
        _snprintf_s(buf, sizeof buf, _TRUNCATE, ";%s:%X", fr[i].mod >= 0 && fr[i].mod < g_pdN ? g_pdMods[fr[i].mod].name : "?", fr[i].fn);
        key += buf;
    }
    b.folded[key]++;
}

static void install(uint8_t* eng, bool prof, int lazy) {
    struct H { const Site* s; void* d; gen4_t* o; } hs[] = {
        { &kSiteSave, (void*)hk_save, &g_saveOrig }, { &kSiteFullGc, (void*)hk_gc, &g_gcOrig }, { &kSiteStoreSave, (void*)hk_store, &g_storeOrig },
        { &kSiteStoreIdx, (void*)hk_idx, &g_idxOrig }, { &kSiteStoreObjs, (void*)hk_objs, &g_objsOrig }, { &kSiteSaveObj, (void*)hk_save_obj, &g_saveObjOrig },
        { &kSiteMeta, (void*)hk_meta, &g_metaOrig }, { &kSiteFileWrite, (void*)hk_write, &g_writeOrig } };
    if (lazy) {
        HMODULE lua = GetModuleHandleW(L"lua-5.1.5.dll");
        g_setLazy = lua ? (fullgc_lazy_t)GetProcAddress(lua, "radiant_fullgc_lazy") : nullptr;
        g_lazyMode = g_setLazy ? lazy : 0;
        logf("save_gc_lazy (the save's full GC leaves its last sweep to the incremental collector): %s", g_setLazy ?
             (lazy >= 2 ? "ON for every other save (odd = lazy)" : "ON") : "OFF (this lua-5.1.5.dll has no radiant_fullgc_lazy)");
        if (!g_setLazy && !prof) return;
    }
    g_prof = prof;
    const int n = prof ? 8 : 2;                            // without the profiler: only the save + full GC hooks
    int ok = 0;
    // the save hook goes in last: no step hook can see g_active before all of them are live
    for (int i = 1; i < n; i++) if (install_hook(eng + hs[i].s->rva, hs[i].s->expect, hs[i].s->stolen, hs[i].d, hs[i].s->name, (void**)hs[i].o)) ok++;
    if (ok == n - 1 && install_hook(eng + hs[0].s->rva, hs[0].s->expect, hs[0].s->stolen, hs[0].d, hs[0].s->name, (void**)hs[0].o)) ok++;
    if (ok != n) { g_lazyMode = 0; g_setLazy = nullptr; }
    g_svpOn = prof && ok == n && g_feat.nativeProf >= 2;
    if (prof)
        logf("save_prof (steps of Simulation::Save 0x77F200 -> save_prof.tsv): %s; save stacks: %s", ok == n ? "ON" : "OFF (hook failed)",
             g_svpOn ? "ON (save_stacks_<n>.tsv)" : "OFF (needs native_prof=2 or 3)");
    else if (ok != n) logf("REFUSED save_gc_lazy: hook failed");
}
}  // namespace svp
static void svp_sample(const NpFrame* fr, int n, LONG tagA) { svp::sample(fr, n, tagA); }
