// render_probe.h - render FPS measurement for 1.1 item 24 (docs\render_probe_item24.md). Measurement only, both off by
// default; nothing that is drawn or simulated changes.
//
//   frame_clock=1    The engine's SwapBuffers import (GDI32 IAT) wrapped by a stopwatch, nothing else: no pipeline,
//                    particle, icon or settings hooks (unlike gfx / gfx_diag), so it may run in bench_run -Vanilla (the
//                    base game). Frame time = the interval between SwapBuffers returns (gfx_diag's definition). Writes
//                    frame_clock.tsv (one row per 10 s, gfx_frames.tsv's statistics) and summary.txt fc_* keys.
//   client_phases=1  The engine's phase marker 0x7A6F00 (FUN_1807a6f00(name): every client / render phase starts with it,
//                    docs\re_client_frame.md) timed on the client thread: per frame, the ms from each marker to the next.
//                    A frame = from one "rendering frame" marker to the next (the one marker every loop iteration hits).
//                    Nested inside the marker phases: the client Lua GC loop 0xC74010 (in "send msgs"; + the deadline it
//                    got), the fog-of-war render 0x888610 (in "render"), the SwapBuffers call (in "render swap"), and the
//                    engine's own batch counter (Horde StatManager, stat 0x65 "Batches" = draw calls of the 3D scene; it is
//                    reset right before "render load res" every frame) read at "render load res" and "render swap".
//                    Writes client_phases.tsv (per second, one row per phase), client_frames.tsv (per second, frame
//                    totals) and summary.txt cp_* keys.
//   msgs_probe=1     (with client_phases=1) the split of "process msgs" 0x264FB0 (applying the server's object stream, inside
//                    the "send msgs" phase): the engine's scoped zones (begin 0x7A6C10 / end 0x7A6CC0, paired by the scope
//                    object's address) on the client thread while "process msgs" runs - process read queue, update object
//                    (one per object updated), end update and any zone nested in them - plus the LuaObject -> Lua table
//                    rebuild 0x7C8460 (outermost call; one per DataStore rebuilt). Rows "msg:<zone>" in client_phases.tsv,
//                    summary.txt cp_*_phase(msg:...) and cp_*_msg_worst(...) (per-second worst frame over the run / window).
// render_probe.req in the run folder (read once a second, then deleted): "label=NAME" tags the following rows (views of a
// test script), "window=N" starts an N-second measurement window (bench_run -FrameClock writes it at the start of its
// measure window): when it ends, render_probe_window.txt gets the window's fc_ / cp_ keys and summary.txt keeps them.
#include "frame_stats_core.h"
#include "msgs_zone_core.h"

namespace rprobe {

static uint8_t* g_eng;
static int64_t qnow() { LARGE_INTEGER t; QueryPerformanceCounter(&t); return t.QuadPart; }
static double tk_ms(int64_t t) { return (double)t * 1000.0 / (double)g_qpf.QuadPart; }

// ---------------------------------------------------------------- shared: label, window, request file
static char g_label[48] = "-";
enum { WIN_NONE = 0, WIN_RUNNING = 1, WIN_DONE = 2 };
static volatile LONG g_win = WIN_NONE;
static int64_t g_winStart, g_winEnd;                      // qpc
static int g_winReqS;                                      // the length asked for
static SRWLOCK g_totLock = SRWLOCK_INIT;                  // run / window totals (client thread writes, snapshot thread reads)
static inline bool in_window(int64_t t) { return g_win == WIN_RUNNING && t >= g_winStart && t < g_winEnd; }
static void tick_second(int64_t now);                     // (below: request file, window end)

// ---------------------------------------------------------------- frame_clock
typedef BOOL (WINAPI* swap_t)(HDC);
static swap_t g_swapOrig;
static bool g_fcOn;
static int64_t g_fcLast, g_fcRowStart;
static std::vector<float> g_fcRow;                         // frame times of the current 10 s row (client thread)
static int64_t g_fcRowSwap;                                // ticks inside SwapBuffers in this row
static FILE* g_fcTsv;
static frstat::Hist* g_fcRun;                               // since the first frame (under g_totLock)
static frstat::Hist* g_fcWin;                               // the render_probe.req window
static unsigned g_fcRows;

static void fc_row(int64_t now) {
    double secs = (double)(now - g_fcRowStart) / (double)g_qpf.QuadPart;
    const size_t n = g_fcRow.size();
    frstat::Summary s = frstat::summarize(g_fcRow, secs);
    if (!g_fcTsv) {
        g_fcTsv = open_run_file(L"frame_clock.tsv", L"w");
        if (g_fcTsv) fprintf(g_fcTsv, "t_s\tlabel\tframes\tsecs\tfps\tmean_ms\tp50_ms\tp95_ms\tp99_ms\tmax_ms\tlow1_fps\tlow01_fps\tframes_over_33ms\tframes_over_50ms\tswap_call_ms_per_frame\n");
    }
    if (g_fcTsv) {
        fprintf(g_fcTsv, "%.1f\t%s\t%zu\t%.2f\t%.2f\t%.3f\t%.2f\t%.2f\t%.2f\t%.2f\t%.2f\t%.2f\t%zu\t%zu\t%.3f\n", ms_since_start() / 1000.0, g_label, n, secs,
                s.fps, s.meanMs, s.p50, s.p95, s.p99, s.maxMs, s.low1, s.low01, s.over33, s.over50, n ? tk_ms(g_fcRowSwap) / (double)n : 0.0);
        fflush(g_fcTsv);
    }
    if (++g_fcRows % 6 == 0)                               // hook.log once a minute (the whole run: summary.txt fc_run_*)
        logf("frame_clock: last 10 s %.1f fps, frame ms p50 %.2f p99 %.2f max %.1f, 1%% low %.1f fps (%zu frames)", s.fps, s.p50, s.p99, s.maxMs, s.low1, n);
    g_fcRow.clear(); g_fcRowSwap = 0; g_fcRowStart = now;
}
static void fc_frame(int64_t t, int64_t swapTicks) {
    if (!g_fcLast) { g_fcLast = g_fcRowStart = t; return; }
    const float ms = (float)tk_ms(t - g_fcLast);
    g_fcLast = t;
    g_fcRow.push_back(ms); g_fcRowSwap += swapTicks;
    AcquireSRWLockExclusive(&g_totLock);
    g_fcRun->add(ms);
    if (in_window(t)) g_fcWin->add(ms);
    ReleaseSRWLockExclusive(&g_totLock);
    if (t - g_fcRowStart >= 10 * g_qpf.QuadPart) fc_row(t);
}

// ---------------------------------------------------------------- client_phases
// 0x7A6F00 FUN_1807a6f00(const char* name): `push rdi; sub rsp, 20h` (6 bytes) then `mov edx, [rip+_tls_index]`; the name
// is in rcx (a string literal). Callers go through the thunk; the hook sits on the function itself.
static const Site kSiteMark = { 0x7A6F00, {0x40,0x57,0x48,0x83,0xEC,0x20,0x8B,0x15,0xBC,0xD4,0xE7,0x01,0x48,0x8B,0xF9,0x65}, 6,
                                "engine phase marker (client_phases)" };
// 0x888610 HordeRenderer fog-of-war render (this in rcx): `mov rax, rsp; push rbp; push rbx; push rsi; push rdi` (7 bytes)
static const Site kSiteFow = { 0x888610, {0x48,0x8B,0xC4,0x55,0x53,0x56,0x57,0x41,0x55,0x41,0x56,0x41,0x57,0x48,0x8D,0xA8}, 7,
                               "fog-of-war render (client_phases)" };
static const uint32_t kRvaStatManager = 0x3965A68;        // Horde3D StatManager* (+0 tris, +4 batches; getStat 0x122CCF0)
static gen4_t g_markOrig, g_fowOrig, g_gcOwnOrig;
static bool g_cpOn;
static volatile DWORD g_cpTid;                             // the client thread (first caller of "rendering frame")
static volatile LONG64 g_otherMarks;                       // marker calls on other threads (CEF paint etc.), not timed

enum { PX_FRAME = 0, PX_GC = 1, PX_FOW = 2, PX_SWAP = 3, PX_FIRST_MARK = 4 };
static const int kMaxPh = 64;
static bool g_isMsg[kMaxPh];                               // msgs_probe rows (nested in "send msgs"; not marker phases)
static bool g_msgOn;                                       // msgs_probe installed
struct PhName { char name[40]; int parent; };              // parent: the enclosing phase (nested rows: the marker phase of
                                                           // their last call, normally send msgs / render / render swap), -2 "frame"
static PhName g_ph[kMaxPh];
static int g_phN;
static struct { const char* p; int idx; } g_alias[96];     // marker name pointer -> phase index
static int g_aliasN;
static int g_ixFrameMark = -1, g_ixLoadRes = -1, g_ixSwap = -1, g_ixOverflow = -1;

// per frame (client thread)
static int64_t g_fr[kMaxPh]; static uint32_t g_frCalls[kMaxPh];
static int g_cur = -1; static int64_t g_curT, g_frStart;
static uint32_t g_bat0, g_tri0; static bool g_batOk;
static int64_t g_frBatches = -1, g_frTris, g_frFowBatches;
static double g_frGcLeft, g_frGcOver; static uint32_t g_frGcN;

// per second (client thread)
struct Sec {
    std::vector<float> perFrame[kMaxPh];
    int64_t sum[kMaxPh] = {}; uint64_t calls[kMaxPh] = {};
    uint32_t frames = 0;
    std::vector<float> batches;
    double tris = 0, fowBatches = 0, gcLeft = 0, gcOver = 0; uint32_t gcN = 0, gcFramesOver = 0;
    int64_t longest = 0; int longestPh = -1; int64_t longestPhTicks = 0;
};
static Sec* g_sec;
static int64_t g_secStart;
static FILE *g_cpTsv, *g_cfTsv;
static unsigned g_cpRows;

// run / window totals (under g_totLock)
struct Tot {
    int64_t ticks[kMaxPh] = {}; uint64_t calls[kMaxPh] = {};
    int64_t maxTicks[kMaxPh] = {}; uint32_t maxCalls[kMaxPh] = {};   // the longest frame / most calls in one frame per row
    mzone::SecWorst worst[kMaxPh];                         // msgs_probe rows: the per-second worst frame
    uint64_t frames = 0, batchFrames = 0; double batches = 0, tris = 0, fowBatches = 0;
    double gcLeft = 0, gcOver = 0; uint64_t gcN = 0, gcFramesOver = 0;
    void add_frame(const int64_t* fr, const uint32_t* fc, int n, int64_t bat, int64_t tri, int64_t fowBat, double gl, double go, uint32_t gn) {
        frames++;
        for (int i = 0; i < n; i++) {
            ticks[i] += fr[i]; calls[i] += fc[i];
            if (fr[i] > maxTicks[i]) maxTicks[i] = fr[i];
            if (fc[i] > maxCalls[i]) maxCalls[i] = fc[i];
        }
        if (bat >= 0) { batchFrames++; batches += (double)bat; tris += (double)tri; }
        fowBatches += (double)fowBat; gcLeft += gl; gcOver += go; gcN += gn; if (go > 0.0) gcFramesOver++;
    }
};
static Tot* g_cpRun;
static Tot* g_cpWin;

static uint32_t* stat_mgr() { return g_eng ? *(uint32_t* volatile*)(g_eng + kRvaStatManager) : nullptr; }

static int add_phase(const char* name, int parent) {
    if (g_phN >= kMaxPh - 1) return g_ixOverflow;
    AcquireSRWLockExclusive(&g_totLock);                  // the snapshot thread reads g_ph / g_phN under the lock
    int i = g_phN;
    strncpy_s(g_ph[i].name, name, _TRUNCATE);
    g_ph[i].parent = parent;
    g_phN = i + 1;
    ReleaseSRWLockExclusive(&g_totLock);
    return i;
}
static int lookup(const char* p) {
    for (int i = 0; i < g_aliasN; i++) if (g_alias[i].p == p) return g_alias[i].idx;
    char buf[40] = "?";
    __try { size_t k = 0; for (; k < sizeof(buf) - 1 && p[k]; k++) buf[k] = p[k]; buf[k] = 0; }   // engine literals; SEH for safety
    __except (EXCEPTION_EXECUTE_HANDLER) { strcpy_s(buf, "?"); }
    int idx = -1;
    for (int i = PX_FIRST_MARK; i < g_phN; i++) if (!strcmp(g_ph[i].name, buf)) { idx = i; break; }
    if (idx < 0) {
        idx = add_phase(buf, -2);
        if (idx >= 0) {
            if (!strcmp(buf, "rendering frame")) g_ixFrameMark = idx;
            else if (!strcmp(buf, "render load res")) g_ixLoadRes = idx;
            else if (!strcmp(buf, "render swap")) g_ixSwap = idx;
        }
    }
    if (g_aliasN < (int)(sizeof(g_alias) / sizeof(g_alias[0]))) g_alias[g_aliasN++] = { p, idx };
    return idx;
}

static const char* parent_name(int i) {
    int p = g_ph[i].parent;
    return p == -2 ? "frame" : (p >= 0 && p < g_phN ? g_ph[p].name : "-");
}
static void cp_flush_second(int64_t now) {
    Sec& s = *g_sec;
    double secs = (double)(now - g_secStart) / (double)g_qpf.QuadPart;
    const double t = ms_since_start() / 1000.0, fr = s.frames ? (double)s.frames : 1.0;
    if (!g_cpTsv) {
        g_cpTsv = open_run_file(L"client_phases.tsv", L"w");
        if (g_cpTsv) fprintf(g_cpTsv, "t_s\tlabel\tphase\tparent\tframes\tcalls_per_frame\tms_per_frame\tp50_ms\tp99_ms\tmax_ms\tshare_pct\n");
        g_cfTsv = open_run_file(L"client_frames.tsv", L"w");
        if (g_cfTsv) fprintf(g_cfTsv, "t_s\tlabel\tframes\tfps\tframe_ms\tp50_ms\tp99_ms\tmax_ms\tlow1_fps\tlongest_ms\tlongest_phase\tlongest_phase_ms"
                                      "\tbatches_per_frame\tbatches_p99\ttris_k_per_frame\tfow_batches_per_frame\tgc_deadline_left_ms\tgc_over_ms_per_frame"
                                      "\tgc_frames_over\tother_thread_marks\n");
    }
    const double frameMs = tk_ms(s.sum[PX_FRAME]) / fr;
    if (g_cpTsv && s.frames) {
        for (int i = 0; i < g_phN; i++) {
            if (!s.calls[i]) continue;
            std::vector<float>& v = s.perFrame[i];
            std::sort(v.begin(), v.end());
            double ms = tk_ms(s.sum[i]) / fr;
            fprintf(g_cpTsv, "%.1f\t%s\t%s\t%s\t%u\t%.2f\t%.3f\t%.3f\t%.3f\t%.3f\t%.1f\n", t, g_label, g_ph[i].name, i == PX_FRAME ? "-" : parent_name(i),
                    s.frames, (double)s.calls[i] / fr, ms, frstat::pct_sorted(v.data(), v.size(), 0.5), frstat::pct_sorted(v.data(), v.size(), 0.99),
                    v.empty() ? 0.0 : v.back(), frameMs > 0 ? 100.0 * ms / frameMs : 0.0);
        }
        fflush(g_cpTsv);
    }
    if (g_cfTsv && s.frames) {
        const std::vector<float>& fv = s.perFrame[PX_FRAME];   // (sorted above: every frame has a "frame" entry)
        std::vector<float>& bv = s.batches; std::sort(bv.begin(), bv.end());
        double bsum = 0; for (float b : bv) bsum += b;
        const double bn = bv.empty() ? 1.0 : (double)bv.size();
        fprintf(g_cfTsv, "%.1f\t%s\t%u\t%.2f\t%.3f\t%.3f\t%.3f\t%.3f\t%.2f\t%.2f\t%s\t%.2f\t%.1f\t%.0f\t%.1f\t%.1f\t%.3f\t%.3f\t%u\t%lld\n",
                t, g_label, s.frames, secs > 0 ? s.frames / secs : 0.0, frameMs, frstat::pct_sorted(fv.data(), fv.size(), 0.5),
                frstat::pct_sorted(fv.data(), fv.size(), 0.99), fv.empty() ? 0.0 : fv.back(), frstat::low_fps_sorted(fv.data(), fv.size(), 0.01),
                tk_ms(s.longest), s.longestPh >= 0 ? g_ph[s.longestPh].name : "-", tk_ms(s.longestPhTicks),
                bv.empty() ? -1.0 : bsum / bn, bv.empty() ? -1.0 : (double)frstat::pct_sorted(bv.data(), bv.size(), 0.99),
                bv.empty() ? -1.0 : s.tris / bn / 1000.0, s.fowBatches / fr, s.gcN ? s.gcLeft / s.gcN : 0.0, s.gcOver / fr, s.gcFramesOver,
                (long long)g_otherMarks);
        fflush(g_cfTsv);
    }
    float mx[kMaxPh]; bool anyMsg = false;                 // msgs_probe: this second's worst frame of each msg row
    for (int i = 0; i < g_phN; i++) {
        mx[i] = 0.0f;
        if (!g_isMsg[i] || !s.frames) continue;
        for (float x : s.perFrame[i]) if (x > mx[i]) mx[i] = x;
        anyMsg = true;
    }
    if (++g_cpRows % 60 == 0 && s.frames) {                // hook.log once a minute: the five biggest marker phases
        int top[5] = { -1, -1, -1, -1, -1 };
        for (int i = PX_FIRST_MARK; i < g_phN; i++) {
            if (g_isMsg[i]) continue;                      // (nested rows)
            for (int k = 0; k < 5; k++) if (top[k] < 0 || s.sum[i] > s.sum[top[k]]) { for (int j = 4; j > k; j--) top[j] = top[j - 1]; top[k] = i; break; }
        }
        char line[512]; int o = 0;
        for (int k = 0; k < 5 && top[k] >= 0; k++) o += sprintf_s(line + o, sizeof(line) - o, "%s%s %.2f", k ? ", " : "", g_ph[top[k]].name, tk_ms(s.sum[top[k]]) / fr);
        if (!o) line[0] = 0;
        logf("client_phases: last second %u frames, %.2f ms per frame: %s ms; lua_gc %.2f, fow %.2f, swap %.2f ms", s.frames, frameMs, line,
             tk_ms(s.sum[PX_GC]) / fr, tk_ms(s.sum[PX_FOW]) / fr, tk_ms(s.sum[PX_SWAP]) / fr);
        if (g_msgOn) {                                     // msgs_probe: each zone's ms per frame / worst frame / calls per frame
            char ml[640]; int mo = 0; ml[0] = 0;
            for (int i = 0; i < g_phN && mo < (int)sizeof(ml) - 96; i++) {
                if (!g_isMsg[i] || !s.calls[i]) continue;
                mo += sprintf_s(ml + mo, sizeof(ml) - mo, "%s%s %.2f (worst %.1f, %.1f/frame)", mo ? ", " : "", g_ph[i].name + 4, tk_ms(s.sum[i]) / fr,
                                (double)mx[i], (double)s.calls[i] / fr);
            }
            logf("msgs_probe: last second, ms per frame: %s", mo ? ml : "no process msgs zone");
        }
    }
    if (anyMsg) {                                          // into the run / window per-second worst lists
        AcquireSRWLockExclusive(&g_totLock);
        const bool win = in_window(now);
        for (int i = 0; i < g_phN; i++) if (g_isMsg[i]) { g_cpRun->worst[i].add(mx[i]); if (win) g_cpWin->worst[i].add(mx[i]); }
        ReleaseSRWLockExclusive(&g_totLock);
    }
    for (int i = 0; i < kMaxPh; i++) { s.perFrame[i].clear(); s.sum[i] = 0; s.calls[i] = 0; }
    s.frames = 0; s.batches.clear(); s.tris = s.fowBatches = s.gcLeft = s.gcOver = 0; s.gcN = s.gcFramesOver = 0;
    s.longest = 0; s.longestPh = -1; s.longestPhTicks = 0;
    g_secStart = now;
}
static void frame_close(int64_t now) {
    if (g_frStart) {
        g_fr[PX_FRAME] = now - g_frStart; g_frCalls[PX_FRAME] = 1;
        Sec& s = *g_sec;
        const int n = g_phN;
        for (int i = 0; i < n; i++) { s.perFrame[i].push_back((float)tk_ms(g_fr[i])); s.sum[i] += g_fr[i]; s.calls[i] += g_frCalls[i]; }
        s.frames++;
        if (g_frBatches >= 0) { s.batches.push_back((float)g_frBatches); s.tris += (double)g_frTris; }
        s.fowBatches += (double)g_frFowBatches; s.gcLeft += g_frGcLeft; s.gcOver += g_frGcOver; s.gcN += g_frGcN; if (g_frGcOver > 0) s.gcFramesOver++;
        if (g_fr[PX_FRAME] > s.longest) {
            s.longest = g_fr[PX_FRAME]; s.longestPh = -1; s.longestPhTicks = 0;
            for (int i = PX_FIRST_MARK; i < n; i++) if (!g_isMsg[i] && g_fr[i] > s.longestPhTicks) { s.longestPhTicks = g_fr[i]; s.longestPh = i; }
        }
        AcquireSRWLockExclusive(&g_totLock);
        g_cpRun->add_frame(g_fr, g_frCalls, n, g_frBatches, g_frTris, g_frFowBatches, g_frGcLeft, g_frGcOver, g_frGcN);
        if (in_window(now)) g_cpWin->add_frame(g_fr, g_frCalls, n, g_frBatches, g_frTris, g_frFowBatches, g_frGcLeft, g_frGcOver, g_frGcN);
        ReleaseSRWLockExclusive(&g_totLock);
        if (!g_secStart) g_secStart = g_frStart;
        if (now - g_secStart >= g_qpf.QuadPart) cp_flush_second(now);
    }
    memset(g_fr, 0, sizeof(g_fr)); memset(g_frCalls, 0, sizeof(g_frCalls));
    g_frBatches = -1; g_frTris = 0; g_frFowBatches = 0; g_frGcLeft = g_frGcOver = 0; g_frGcN = 0; g_batOk = false;
    g_frStart = now;
}
static void on_mark(const char* name, int64_t now) {
    const int idx = lookup(name);
    if (g_cur >= 0) g_fr[g_cur] += now - g_curT;
    if (idx >= 0 && idx == g_ixFrameMark) { frame_close(now); if (!g_swapOrig) tick_second(now); }
    if (idx >= 0) {
        g_frCalls[idx]++;
        if (idx == g_ixLoadRes) {                          // batch counter just reset by the engine (0x1234890)
            if (uint32_t* sm = stat_mgr()) { g_bat0 = sm[1]; g_tri0 = sm[0]; g_batOk = true; }
        } else if (idx == g_ixSwap && g_batOk) {           // every draw of the frame is done
            if (uint32_t* sm = stat_mgr()) {
                uint32_t b = sm[1], tr = sm[0];
                if (b >= g_bat0) { g_frBatches = b - g_bat0; g_frTris = tr >= g_tri0 ? tr - g_tri0 : 0; }
            }
            g_batOk = false;
        }
    }
    g_cur = idx; g_curT = now;
}
static uint64_t hk_mark(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    const DWORD tid = GetCurrentThreadId();
    if (tid == g_cpTid) on_mark((const char*)a, qnow());
    else if (!g_cpTid) {
        bool first = false;
        __try { first = a && !strcmp((const char*)a, "rendering frame"); } __except (EXCEPTION_EXECUTE_HANDLER) { first = false; }
        if (first) {
            g_cpTid = tid; g_rpClientTid = tid;
            logf("client_phases: client thread %lu (first \"rendering frame\" marker)", (unsigned long)tid);
            on_mark((const char*)a, qnow());
        }
    } else InterlockedIncrement64(&g_otherMarks);
    return g_markOrig(a, b, c, d);
}
static uint64_t hk_fow(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    if (GetCurrentThreadId() != g_cpTid) return g_fowOrig(a, b, c, d);
    uint32_t* sm = stat_mgr();
    const uint32_t b0 = sm ? sm[1] : 0;
    const int64_t t0 = qnow();
    uint64_t r = g_fowOrig(a, b, c, d);
    g_fr[PX_FOW] += qnow() - t0; g_frCalls[PX_FOW]++; g_ph[PX_FOW].parent = g_cur;
    if (sm) { uint32_t b1 = sm[1]; if (b1 >= b0) g_frFowBatches += b1 - b0; }
    return r;
}
// the client Lua GC loop 0xC74010(scriptHost, Deadline*): Deadline+0 = the expiry time (an_deadline_ofs_ms reads it the
// way 0x69C4E0 does). Called by hk_phase<PH_GC> (phases=1) or by our own hook (phases=0), client thread only.
static uint64_t gc_timed(gen4_t orig, uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    const double left0 = b ? an_deadline_ofs_ms(b, 0) : 0.0;
    const int64_t t0 = qnow();
    uint64_t r = orig(a, b, c, d);
    const int64_t t1 = qnow();
    const double left1 = b ? an_deadline_ofs_ms(b, 0) : 0.0;
    g_fr[PX_GC] += t1 - t0; g_frCalls[PX_GC]++; g_ph[PX_GC].parent = g_cur;
    g_frGcLeft += left0; g_frGcN++;
    if (left1 < 0.0) g_frGcOver += -left1;
    return r;
}
static uint64_t hk_gc_own(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    if (g_cpTid && GetCurrentThreadId() == g_cpTid) return gc_timed(g_gcOwnOrig, a, b, c, d);
    return g_gcOwnOrig(a, b, c, d);
}

// ---------------------------------------------------------------- msgs_probe: the zones of "process msgs"
// Scoped zone begin 0x7A6C10(scope, const char* name) / end 0x7A6CC0(scope) (the engine's profiler zones; a no-op unless a
// thread turned its profiler on, but always called). Shared by every thread and zone: the hooks only look at the client
// thread while "process msgs" (name pointer = the literal 0x1B7FD60 its lea loads) runs.
static const Site kSiteZoneBegin = { 0x7A6C10, {0x48,0x89,0x5C,0x24,0x08,0x57,0x48,0x83,0xEC,0x20,0x44,0x8B,0x05,0xA7,0xD7,0xE7}, 10,
                                     "scoped zone begin (msgs_probe)" };
static const Site kSiteZoneEnd = { 0x7A6CC0, {0x48,0x83,0xEC,0x38,0x48,0xC7,0x44,0x24,0x20,0xFE,0xFF,0xFF,0xFF,0x48,0x8B,0x41}, 13,
                                   "scoped zone end (msgs_probe)" };
// 0x7C8460(dst, LuaObject*, ...): a LuaObject -> a new Lua table (a changed DataStore's whole table; 3 register arguments)
static const Site kSiteRebuild = { 0x7C8460, {0x48,0x8B,0xC4,0x55,0x57,0x41,0x56,0x48,0x8B,0xEC,0x48,0x81,0xEC,0x80,0x00,0x00}, 7,
                                   "LuaObject -> Lua table (msgs_probe)" };
// checked, not hooked: the zone functions and the lea of each one's zone name, followed by the call of the begin thunk
static const uint32_t kRvaZoneBeginThunk = 0x50538, kRvaZoneEndThunk = 0x2F61C, kRvaRebuildThunk = 0x7240D;
struct ZoneSite { uint32_t fn; uint8_t head[16]; uint32_t lea, call, str; const char* text; };
static const ZoneSite kZoneSites[] = {
    { 0x264FB0, {0x40,0x57,0x48,0x83,0xEC,0x50,0x48,0xC7,0x44,0x24,0x20,0xFE,0xFF,0xFF,0xFF,0x48}, 0x264FC7, 0x264FD3, 0x1B7FD60, "process msgs" },
    { 0x22BEC0, {}, 0x22BEE3, 0x22BEEF, 0x1B7FD70, "process read queue" },   // (prologue not checked: net_probe hooks it)
    { 0x23E6B0, {0x40,0x55,0x53,0x56,0x57,0x41,0x56,0x48,0x8D,0x6C,0x24,0xE0,0x48,0x81,0xEC,0x20}, 0x23E6D2, 0x23E6DD, 0x1B7FC78, "update object" },
    { 0x21B6E0, {0x40,0x55,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57,0x48,0x8D,0xAC,0x24}, 0x21B711, 0x21B71F, 0x1B7FA80, "end update" },
};
static const int kMaxMsgRows = 16;                         // named zone rows; more -> "msg:(other)"
static gen4_t g_zbOrig, g_zeOrig, g_rbOrig;
static const char* g_msgsName;                             // eng + 0x1B7FD60
static bool g_inMsgs;                                      // client thread: inside "process msgs"
static int g_rbDepth;
static mzone::Stack g_zs;
static int g_ixMsgs = -1, g_ixRebuild = -1, g_ixMsgOther = -1, g_msgRows;
static struct { const char* p; int idx; } g_msgAlias[48];  // zone name pointer -> row
static int g_msgAliasN;

static int msg_row(const char* p, int parent) {
    for (int i = 0; i < g_msgAliasN; i++) if (g_msgAlias[i].p == p) return g_msgAlias[i].idx;
    char buf[40] = "msg:";
    __try { size_t k = 4; for (; k < sizeof(buf) - 1 && p[k - 4]; k++) buf[k] = p[k - 4]; buf[k] = 0; }
    __except (EXCEPTION_EXECUTE_HANDLER) { strcpy_s(buf, "msg:?"); }
    int idx = -1;
    for (int i = PX_FIRST_MARK; i < g_phN; i++) if (g_isMsg[i] && !strcmp(g_ph[i].name, buf)) { idx = i; break; }
    if (idx < 0) {
        if (g_msgRows < kMaxMsgRows && g_phN < kMaxPh - 1) { idx = add_phase(buf, parent); g_isMsg[idx] = true; g_msgRows++; }
        else idx = g_ixMsgOther;
    }
    if (g_msgAliasN < (int)(sizeof(g_msgAlias) / sizeof(g_msgAlias[0]))) g_msgAlias[g_msgAliasN++] = { p, idx };
    return idx;
}
static uint64_t hk_zone_begin(uint64_t scope, uint64_t name, uint64_t c, uint64_t d) {
    const uint64_t r = g_zbOrig(scope, name, c, d);
    if (g_inMsgs || (const char*)name == g_msgsName) {
        if (GetCurrentThreadId() == g_cpTid && g_cpTid) {
            int row;
            if ((const char*)name == g_msgsName) {         // a new "process msgs": whatever was left open is dropped
                g_zs.unpaired += (uint64_t)g_zs.n; g_zs.reset(); g_rbDepth = 0; g_inMsgs = true;
                row = g_ixMsgs; g_ph[row].parent = g_cur;
            } else {
                const int top = g_zs.top_row();
                row = msg_row((const char*)name, top >= 0 ? top : g_cur);
                g_ph[row].parent = top >= 0 ? top : g_cur;
            }
            g_zs.push((const void*)scope, row, qnow());
        }
    }
    return r;
}
static uint64_t hk_zone_end(uint64_t scope, uint64_t b, uint64_t c, uint64_t d) {
    if (g_inMsgs && GetCurrentThreadId() == g_cpTid) {
        const int64_t t = qnow();
        mzone::Entry e;
        if (g_zs.pop((const void*)scope, e)) {
            g_fr[e.row] += t - e.t0; g_frCalls[e.row]++;
            if (e.row == g_ixMsgs) { g_inMsgs = false; g_zs.reset(); }
        }
    }
    return g_zeOrig(scope, b, c, d);
}
static uint64_t hk_rebuild(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    if (!g_inMsgs || GetCurrentThreadId() != g_cpTid) return g_rbOrig(a, b, c, d);
    if (g_rbDepth++) { const uint64_t r = g_rbOrig(a, b, c, d); g_rbDepth--; return r; }   // nested: inside the outer call's time
    const int top = g_zs.top_row();
    const int64_t t0 = qnow();
    const uint64_t r = g_rbOrig(a, b, c, d);
    g_fr[g_ixRebuild] += qnow() - t0; g_frCalls[g_ixRebuild]++; g_ph[g_ixRebuild].parent = top >= 0 ? top : g_cur;
    g_rbDepth = 0;
    return r;
}
static const char* msgs_check(uint8_t* e) {
    const Site* hooked[] = { &kSiteZoneBegin, &kSiteZoneEnd, &kSiteRebuild };
    for (const Site* s : hooked) if (memcmp(e + s->rva, s->expect, 16)) return s->name;
    const struct { uint32_t thunk, fn; } th[] = { { kRvaZoneBeginThunk, kSiteZoneBegin.rva }, { kRvaZoneEndThunk, kSiteZoneEnd.rva }, { kRvaRebuildThunk, kSiteRebuild.rva } };
    for (const auto& t : th) {
        const uint8_t* p = e + t.thunk;
        if (p[0] != 0xE9 || p + 5 + *(const int32_t*)(p + 1) != e + t.fn) return "a zone / rebuild thunk";
    }
    static const uint8_t kZero[16] = {};
    for (const ZoneSite& z : kZoneSites) {
        if (memcmp(z.head, kZero, 16) && memcmp(e + z.fn, z.head, 16)) return z.text;
        const uint8_t* l = e + z.lea;                      // lea rdx, [rip + name]
        if (l[0] != 0x48 || l[1] != 0x8D || l[2] != 0x15 || l + 7 + *(const int32_t*)(l + 3) != e + z.str) return z.text;
        const uint8_t* c = e + z.call;                     // call the zone begin thunk
        if (c[0] != 0xE8 || c + 5 + *(const int32_t*)(c + 1) != e + kRvaZoneBeginThunk) return z.text;
        if (strcmp((const char*)(e + z.str), z.text)) return z.text;
    }
    return nullptr;
}
static void msgs_install(uint8_t* eng) {
    if (const char* bad = msgs_check(eng)) {
        logf("msgs_probe: STANDS DOWN: %s does not have the expected bytes (other engine build?) - no process msgs split", bad);
        return;
    }
    g_msgsName = (const char*)(eng + kZoneSites[0].str);
    // rows first (the client thread may run the hooks as soon as the first patch is live)
    g_ixMsgs = add_phase("msg:process msgs", -2); g_isMsg[g_ixMsgs] = true;
    g_ixRebuild = add_phase("msg:lua_table_rebuild", g_ixMsgs); g_isMsg[g_ixRebuild] = true;
    g_ixMsgOther = add_phase("msg:(other)", g_ixMsgs); g_isMsg[g_ixMsgOther] = true;
    g_msgAlias[g_msgAliasN++] = { g_msgsName, g_ixMsgs };
    g_msgOn = true;
    // the end and the rebuild first: a begin seen without its end hook would leave "process msgs" open
    const bool ok = install_hook(eng + kSiteZoneEnd.rva, kSiteZoneEnd.expect, kSiteZoneEnd.stolen, (void*)hk_zone_end, kSiteZoneEnd.name, (void**)&g_zeOrig)
                 && install_hook(eng + kSiteRebuild.rva, kSiteRebuild.expect, kSiteRebuild.stolen, (void*)hk_rebuild, kSiteRebuild.name, (void**)&g_rbOrig)
                 && install_hook(eng + kSiteZoneBegin.rva, kSiteZoneBegin.expect, kSiteZoneBegin.stolen, (void*)hk_zone_begin, kSiteZoneBegin.name, (void**)&g_zbOrig);
    if (!ok) {
        logf("msgs_probe: STANDS DOWN: a hook was refused - no process msgs split (hooks already in place pass through)");
        return;                                            // (g_inMsgs never becomes true without the begin hook)
    }
    logf("msgs_probe: zone begin / end + LuaObject rebuild ON (client thread, inside \"process msgs\") -> client_phases.tsv msg:* rows, summary.txt cp_*_msg_*");
}

// ---------------------------------------------------------------- summary keys (summary.txt / render_probe_window.txt)
// A copy taken under g_totLock: the statistics and the file writes then run without the lock, so the client thread
// (which takes it once per frame) never waits for them.
struct Snap {
    frstat::Hist fcRun, fcWin; Tot cpRun, cpWin;
    PhName ph[kMaxPh]; int phN = 0;
    char label[sizeof(g_label)] = {}; LONG win = WIN_NONE; int winReqS = 0;
};
static void take_snap(Snap& s) {
    AcquireSRWLockShared(&g_totLock);
    if (g_fcOn) { s.fcRun = *g_fcRun; s.fcWin = *g_fcWin; }
    if (g_cpOn) { s.cpRun = *g_cpRun; s.cpWin = *g_cpWin; }
    s.phN = g_phN; memcpy(s.ph, g_ph, sizeof(g_ph));
    strcpy_s(s.label, g_label); s.win = g_win; s.winReqS = g_winReqS;
    ReleaseSRWLockShared(&g_totLock);
}
static void write_keys(FILE* f, const Snap& sn, bool window) {
    const char* sc = window ? "win" : "run";
    if (g_fcOn) {
        const frstat::Hist* h = window ? &sn.fcWin : &sn.fcRun;
        frstat::Summary s = h->summary(h->sum / 1000.0);
        fprintf(f, "fc_%s_frames\t%zu\nfc_%s_secs\t%.1f\nfc_%s_fps\t%.2f\nfc_%s_mean_ms\t%.3f\nfc_%s_p50_ms\t%.2f\nfc_%s_p95_ms\t%.2f\nfc_%s_p99_ms\t%.2f\n"
                   "fc_%s_max_ms\t%.2f\nfc_%s_low1_fps\t%.2f\nfc_%s_low01_fps\t%.2f\nfc_%s_frames_over_33ms\t%zu\nfc_%s_frames_over_50ms\t%zu\n",
                sc, s.frames, sc, s.secs, sc, s.fps, sc, s.meanMs, sc, s.p50, sc, s.p95, sc, s.p99, sc, s.maxMs, sc, s.low1, sc, s.low01, sc, s.over33, sc, s.over50);
    }
    if (g_cpOn) {
        const Tot& t = window ? sn.cpWin : sn.cpRun;
        const double fr = t.frames ? (double)t.frames : 1.0, frameMs = tk_ms(t.ticks[PX_FRAME]) / fr;
        fprintf(f, "cp_%s_frames\t%llu\ncp_%s_frame_ms\t%.3f\n", sc, (unsigned long long)t.frames, sc, frameMs);
        for (int i = 1; i < sn.phN; i++) {
            if (!t.calls[i]) continue;
            const double ms = tk_ms(t.ticks[i]) / fr;
            fprintf(f, "cp_%s_phase(%s)\t%.3f\t%.1f\t%.2f\n", sc, sn.ph[i].name, ms, frameMs > 0 ? 100.0 * ms / frameMs : 0.0, (double)t.calls[i] / fr);
        }
        const double bn = t.batchFrames ? (double)t.batchFrames : 1.0;
        fprintf(f, "cp_%s_batches_per_frame\t%.1f\ncp_%s_tris_k_per_frame\t%.1f\ncp_%s_fow_batches_per_frame\t%.1f\n", sc,
                t.batchFrames ? t.batches / bn : -1.0, sc, t.batchFrames ? t.tris / bn / 1000.0 : -1.0, sc, t.fowBatches / fr);
        fprintf(f, "cp_%s_gc_deadline_left_ms\t%.3f\ncp_%s_gc_over_ms_per_frame\t%.3f\ncp_%s_gc_frames_over\t%llu\n", sc,
                t.gcN ? t.gcLeft / (double)t.gcN : 0.0, sc, t.gcOver / fr, sc, (unsigned long long)t.gcFramesOver);
        if (g_msgOn) {
            // msgs_probe: per msg row the per-second worst frame over the run / window (max, median and p90 of the
            // seconds' worst frames, seconds) + the most calls in one frame; then the two counts per frame
            for (int i = 1; i < sn.phN; i++) {
                if (strncmp(sn.ph[i].name, "msg:", 4) || !t.calls[i]) continue;
                const mzone::SecWorst::Result w = t.worst[i].get();
                fprintf(f, "cp_%s_msg_worst(%s)\t%.2f\t%.2f\t%.2f\t%llu\t%u\n", sc, sn.ph[i].name + 4, tk_ms(t.maxTicks[i]), (double)w.p50, (double)w.p90,
                        (unsigned long long)w.seconds, t.maxCalls[i]);
            }
            int ixObj = -1;
            for (int i = 1; i < sn.phN; i++) if (!strcmp(sn.ph[i].name, "msg:update object")) ixObj = i;
            fprintf(f, "cp_%s_msg_objects_updated_per_frame\t%.2f\t%u\ncp_%s_msg_datastores_rebuilt_per_frame\t%.2f\t%u\n", sc,
                    ixObj >= 0 ? (double)t.calls[ixObj] / fr : 0.0, ixObj >= 0 ? t.maxCalls[ixObj] : 0u, sc,
                    g_ixRebuild >= 0 ? (double)t.calls[g_ixRebuild] / fr : 0.0, g_ixRebuild >= 0 ? t.maxCalls[g_ixRebuild] : 0u);
        }
    }
}
static void summary(FILE* f) {
    if (!g_fcOn && !g_cpOn) return;
    Snap* sn = new Snap(); take_snap(*sn);
    fprintf(f, "render_probe_label\t%s\n", sn->label);
    write_keys(f, *sn, false);
    if (sn->win != WIN_NONE) {
        fprintf(f, "render_probe_window\t%s\t%d\n", sn->win == WIN_RUNNING ? "running" : "done", sn->winReqS);
        write_keys(f, *sn, true);
    }
    if (g_cpOn) fprintf(f, "cp_other_thread_marks\t%lld\n", (long long)g_otherMarks);
    if (g_feat.msgsProbe)                                  // (client thread counters; read without the lock: diagnostics)
        fprintf(f, "cp_msgs_probe\t%d\ncp_msgs_unpaired_zones\t%llu\ncp_msgs_stack_overflow\t%llu\ncp_msgs_stray_ends\t%llu\n", g_msgOn ? 1 : 0,
                (unsigned long long)g_zs.unpaired, (unsigned long long)g_zs.overflow, (unsigned long long)g_zs.strayEnds);
    delete sn;
}

static void poll_request(int64_t now) {
    wchar_t p[MAX_PATH]; swprintf_s(p, L"%s\\render_probe.req", g_runDir);
    FILE* f = _wfsopen(p, L"rb", _SH_DENYNO);
    if (!f) return;
    char buf[512] = {}; size_t n = fread(buf, 1, sizeof(buf) - 1, f); fclose(f);
    _wremove(p);
    buf[n] = 0;
    for (char* line = buf; line && *line;) {
        char* nl = strpbrk(line, "\r\n");
        if (nl) *nl = 0;
        int v;
        if (!strncmp(line, "label=", 6)) {
            char lab[sizeof(g_label)] = {}; size_t k = 0;
            for (const char* s = line + 6; *s && k < sizeof(lab) - 1; s++) lab[k++] = (isalnum((unsigned char)*s) || *s == '_' || *s == '-' || *s == '.') ? *s : '_';
            if (!k) strcpy_s(lab, "-");
            AcquireSRWLockExclusive(&g_totLock); strcpy_s(g_label, lab); ReleaseSRWLockExclusive(&g_totLock);
            logf("render_probe: label %s", g_label);
        } else if (sscanf_s(line, "window=%d", &v) == 1 && v > 0 && v <= 86400) {
            AcquireSRWLockExclusive(&g_totLock);
            if (g_fcWin) g_fcWin->clear();
            if (g_cpWin) *g_cpWin = Tot();
            g_winStart = now; g_winEnd = now + (int64_t)v * g_qpf.QuadPart; g_winReqS = v;
            InterlockedExchange(&g_win, WIN_RUNNING);
            ReleaseSRWLockExclusive(&g_totLock);
            logf("render_probe: window of %d s started (label %s)", v, g_label);
        } else if (!strncmp(line, "stop", 4) && g_win == WIN_RUNNING) {
            AcquireSRWLockExclusive(&g_totLock); g_winEnd = now; ReleaseSRWLockExclusive(&g_totLock);
        }
        line = nl ? nl + 1 : nullptr;
        while (line && (*line == '\r' || *line == '\n')) line++;
    }
}
// once a second on the client thread (from SwapBuffers, or from the marker when the swap hook is missing)
static int64_t g_lastSecond;
static void tick_second(int64_t now) {
    if (now - g_lastSecond < g_qpf.QuadPart) return;
    g_lastSecond = now;
    poll_request(now);
    if (g_win == WIN_RUNNING && now >= g_winEnd) {
        AcquireSRWLockExclusive(&g_totLock); InterlockedExchange(&g_win, WIN_DONE); ReleaseSRWLockExclusive(&g_totLock);
        if (FILE* f = open_run_file(L"render_probe_window.txt", L"w")) {   // (once, after the window: its own frames are not delayed)
            Snap* sn = new Snap(); take_snap(*sn);
            fprintf(f, "render_probe_window\tdone\t%d\nrender_probe_label\t%s\n", sn->winReqS, sn->label);
            write_keys(f, *sn, true);
            if (g_cpOn) fprintf(f, "cp_other_thread_marks\t%lld\n", (long long)g_otherMarks);
            delete sn;
            fclose(f);
        }
        logf("render_probe: window of %d s done -> render_probe_window.txt", g_winReqS);
    }
}

static BOOL WINAPI hk_swap(HDC dc) {
    const int64_t t0 = qnow();
    BOOL r = g_swapOrig(dc);
    const int64_t t1 = qnow();
    if (g_cpOn && GetCurrentThreadId() == g_cpTid) { g_fr[PX_SWAP] += t1 - t0; g_frCalls[PX_SWAP]++; g_ph[PX_SWAP].parent = g_cur; }
    if (g_fcOn) fc_frame(t1, t1 - t0);
    tick_second(t1);
    return r;
}

static void install(uint8_t* eng, HMODULE engMod) {
    g_eng = eng;
    g_fcOn = g_feat.frameClock;
    const bool sw = patch_iat(engMod, "GDI32.dll", "SwapBuffers", (void*)hk_swap, (void**)&g_swapOrig);
    if (g_fcOn) {
        if (!sw) { g_fcOn = false; logf("frame_clock: STANDS DOWN: the engine's GDI32 SwapBuffers import was not found"); }
        else {
            g_fcRun = new frstat::Hist(); g_fcWin = new frstat::Hist(); g_fcRow.reserve(4096);
            logf("frame_clock: SwapBuffers IAT stopwatch ON%s -> frame_clock.tsv (10 s rows), summary.txt fc_* keys",
                 g_feat.gfx ? " (chained after gfx's SwapBuffers hook)" : " (only hook on the render path)");
        }
    }
    if (g_feat.clientPhases) {
        // our tables first, then the hooks (the client thread may run them as soon as the patch is live)
        g_sec = new Sec(); g_cpRun = new Tot(); g_cpWin = new Tot();
        add_phase("frame", -1); add_phase("lua_gc", -1); add_phase("fow_render", -1); add_phase("swap_buffers", -1);
        g_ixOverflow = add_phase("(other)", -2);
        for (int i = 0; i < kMaxPh; i++) g_sec->perFrame[i].reserve(256);
        g_cpOn = true;
        if (!install_hook(eng + kSiteMark.rva, kSiteMark.expect, kSiteMark.stolen, (void*)hk_mark, kSiteMark.name, (void**)&g_markOrig)) {
            g_cpOn = false;
            logf("client_phases: STANDS DOWN: the phase marker 0x7A6F00 does not have the expected bytes (other engine build?) - no phase timing");
        } else {
            install_hook(eng + kSiteFow.rva, kSiteFow.expect, kSiteFow.stolen, (void*)hk_fow, kSiteFow.name, (void**)&g_fowOrig);
            const char* gc = "MISSING";
            if (g_feat.phases) {
                if (g_phaseOrig[PH_GC]) { g_rpGcTimed = gc_timed; gc = "ON (through phases' GC hook)"; }
                else gc = "MISSING (phases' GC hook was refused)";
            } else if (install_hook(eng + kSiteGc.rva, kSiteGc.expect, kSiteGc.stolen, (void*)hk_gc_own, "client Lua GC loop (client_phases)", (void**)&g_gcOwnOrig))
                gc = "ON (own hook)";
            logf("client_phases: phase marker ON, fog-of-war render %s, client Lua GC %s, SwapBuffers %s, batch counter %s -> client_phases.tsv, client_frames.tsv",
                 g_fowOrig ? "ON" : "MISSING", gc, sw ? "ON" : "MISSING", stat_mgr() ? "readable" : "not created yet (read per frame)");
            if (g_feat.msgsProbe) msgs_install(eng);
        }
    }
    if (g_feat.msgsProbe && !g_cpOn) logf("msgs_probe: needs client_phases=1 (its frames and rows) - off");
    if (!sw) logf("render_probe: no SwapBuffers hook: render_probe.req is read from the phase marker instead");
}

}  // namespace rprobe

static void rp_summary(FILE* f) { rprobe::summary(f); }
