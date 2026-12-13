// draw_probe.h - what each pipeline draw costs (1.1 B, docs\section_a_fps_load.md). Measurement only, off by default:
// nothing that is drawn changes.
//
//   draw_probe=1   around every Horde drawGeometry 0x12935D0 (one per pipeline DrawGeometry command and per light of a
//                  forward light loop; level "dg") and every LOD pass inside it, 0x1294070 (scene query + sort + draws of
//                  one LOD on one frustum slice; level "q"): calls, CPU ms on the render thread, and the engine's own
//                  batch and triangle counters (Horde StatManager +4 / +0, render_probe.h) before and after. Keyed by the
//                  context name, the LOD argument and the frustum slice. drawGeometry with a negative LOD draws a LOD 0
//                  pass on [start, 0.41] and a LOD 1 pass on [0.39, end] (decompile r43), so "dg" rows include their
//                  "q" rows. Window totals follow render_probe's measure window (bench_run -FrameClock); divide by
//                  cp_win_frames / fc_win_frames of the same window for per-frame values.
//
// The hooks are client_perf.h's hk_draw_geo (light_water_skip) and hk_geo_queue (gfx_light_once): they call g_dpBegin /
// g_dpEnd around the original when set. cperf::install installs both sites when draw_probe is on. Included by
// stonehearth_expanded.cpp after fow_skip.h (rprobe window, logf, g_qpf).

namespace dprobe {

static const int kMaxKeys = 128;
struct Key { char ctx[56]; int level, lod; float fs, fe; };
struct Acc { uint64_t calls; int64_t ticks; uint64_t batches, tris; };
static Key g_keys[kMaxKeys];
static int g_nKeys;
static uint64_t g_overflow, g_otherThread;
static Acc g_run[kMaxKeys], g_win[kMaxKeys];
static SRWLOCK g_lock = SRWLOCK_INIT;
static int64_t g_seenWinStart;
static DWORD g_tid;
static uint8_t* g_eng;
static const uint32_t kRvaStatManager = 0x3965A68;        // Horde3D StatManager* (+0 tris, +4 batches), as render_probe.h

struct Open { int idx; int64_t t0; uint32_t b0, tri0; bool counted; };
static Open g_stack[8];
static int g_depth;

static inline uint32_t* stat_mgr() { return g_eng ? *(uint32_t* volatile*)(g_eng + kRvaStatManager) : nullptr; }

// MSVC std::string (SSO buffer or heap pointer at +0, size +0x10, capacity +0x18) -> at most n - 1 chars
static void copy_ctx(const void* s, char* out, size_t n) {
    out[0] = 0;
    if (!s) return;
    const uint8_t* p = (const uint8_t*)s;
    uint64_t size = *(const uint64_t*)(p + 0x10), capa = *(const uint64_t*)(p + 0x18);
    if (capa < size || size > 4096) { strcpy_s(out, n, "?"); return; }
    const char* c = capa > 15 ? *(const char* const*)p : (const char*)p;
    if (!c) return;
    size_t k = size < n - 1 ? (size_t)size : n - 1;
    memcpy(out, c, k); out[k] = 0;
}
static int find_key(int level, const void* ctx, float fs, float fe, int lod) {
    Key k = {};
    copy_ctx(ctx, k.ctx, sizeof(k.ctx));
    k.level = level; k.lod = lod; k.fs = fs; k.fe = fe;
    for (int i = 0; i < g_nKeys; i++) {
        const Key& e = g_keys[i];
        if (e.level == level && e.lod == lod && e.fs == fs && e.fe == fe && !strcmp(e.ctx, k.ctx)) return i;
    }
    if (g_nKeys >= kMaxKeys) { g_overflow++; return -1; }
    AcquireSRWLockExclusive(&g_lock);
    g_keys[g_nKeys] = k;
    int i = g_nKeys++;
    ReleaseSRWLockExclusive(&g_lock);
    logf("draw_probe: pass %d: %s %s lod %d slice %.3f-%.3f", i, level ? "q " : "dg", k.ctx, lod, fs, fe);
    return i;
}
static void begin(int level, const void* ctx, float fs, float fe, int lod) {
    const DWORD tid = GetCurrentThreadId();                // the stack is the render thread's: other threads only count
    if (!g_tid) g_tid = tid;
    if (tid != g_tid) { InterlockedIncrement64((volatile LONG64*)&g_otherThread); return; }
    if (g_depth >= (int)(sizeof(g_stack) / sizeof(g_stack[0]))) { g_depth++; return; }
    Open& o = g_stack[g_depth++];
    o.counted = true;
    o.idx = find_key(level, ctx, fs, fe, lod);
    const uint32_t* sm = stat_mgr();
    o.b0 = sm ? sm[1] : 0; o.tri0 = sm ? sm[0] : 0;
    LARGE_INTEGER t; QueryPerformanceCounter(&t); o.t0 = t.QuadPart;
}
static void end(int) {
    if (GetCurrentThreadId() != g_tid || g_depth <= 0) return;
    if (g_depth > (int)(sizeof(g_stack) / sizeof(g_stack[0]))) { g_depth--; return; }
    const Open& o = g_stack[--g_depth];
    if (!o.counted || o.idx < 0) return;
    LARGE_INTEGER t; QueryPerformanceCounter(&t);
    const uint32_t* sm = stat_mgr();
    const uint32_t b1 = sm ? sm[1] : 0, tri1 = sm ? sm[0] : 0;
    const uint64_t db = b1 >= o.b0 ? b1 - o.b0 : 0, dt = tri1 >= o.tri0 ? tri1 - o.tri0 : 0;   // a reset mid-call: 0
    const int64_t ticks = t.QuadPart - o.t0;
    AcquireSRWLockExclusive(&g_lock);
    if (rprobe::g_win != rprobe::WIN_NONE && rprobe::g_winStart != g_seenWinStart) {
        memset(g_win, 0, sizeof(g_win)); g_seenWinStart = rprobe::g_winStart;
    }
    Acc* tabs[2] = { g_run, rprobe::in_window(t.QuadPart) ? g_win : nullptr };
    for (Acc* a : tabs) if (a) { a[o.idx].calls++; a[o.idx].ticks += ticks; a[o.idx].batches += db; a[o.idx].tris += dt; }
    ReleaseSRWLockExclusive(&g_lock);
}

static void write_keys(FILE* f, const Acc* a, int n, const char* sc) {
    // dp_<sc>_<level>(<ctx>|lod <l>|<fs>-<fe>)  calls  ms  batches  ktris  (totals over the run / window)
    for (int i = 0; i < n; i++) {
        if (!a[i].calls) continue;
        const Key& k = g_keys[i];
        fprintf(f, "dp_%s_%s(%s|lod %d|%.2f-%.2f)\t%llu\t%.1f\t%llu\t%.1f\n", sc, k.level ? "q" : "dg", k.ctx, k.lod, k.fs, k.fe,
                (unsigned long long)a[i].calls, 1000.0 * (double)a[i].ticks / (double)g_qpf.QuadPart, (unsigned long long)a[i].batches,
                (double)a[i].tris / 1000.0);
    }
}
static void summary(FILE* f) {
    if (!g_feat.drawProbe) return;
    static Acc run[kMaxKeys], win[kMaxKeys];
    int n; LONG w; int64_t ws;
    AcquireSRWLockShared(&g_lock);
    n = g_nKeys; memcpy(run, g_run, sizeof(run)); memcpy(win, g_win, sizeof(win)); w = rprobe::g_win; ws = g_seenWinStart;
    ReleaseSRWLockShared(&g_lock);
    fprintf(f, "dp_active\t%d\ndp_keys\t%d\ndp_key_overflow\t%llu\ndp_other_thread_calls\t%llu\n", cperf::g_cpDrawHooked() ? 1 : 0, n,
            (unsigned long long)g_overflow, (unsigned long long)g_otherThread);
    fprintf(f, "dp_columns\tcalls\tms\tbatches\tktris\n");
    write_keys(f, run, n, "run");
    if (w != rprobe::WIN_NONE && ws) write_keys(f, win, n, "win");
}
static void install(uint8_t* eng) {
    g_eng = eng;
    if (!cperf::g_cpDrawHooked()) { logf("draw_probe: OFF (drawGeometry / LOD pass hooks not installed)"); return; }
    cperf::g_dpBegin = begin; cperf::g_dpEnd = end;
    logf("draw_probe: ON (measurement only: calls, ms, batches, triangles per drawGeometry and LOD pass -> summary.txt dp_*)");
}

}  // namespace dprobe

static void dp_summary(FILE* f) { dprobe::summary(f); }
