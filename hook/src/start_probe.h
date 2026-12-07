// start_probe.h - start_probe=1 (docs\startup_stall.md): what is the game's main thread waiting on during the start-up
// stall (some launches sit 55-92 s between "Initializing crash reporter" and the first mod hash; normal is ~2 s)?
// Included by stonehearth_expanded.cpp after load_prof.h and before load_fixes.h (which reports the first mod hash).
//
// From hook init until 2 s after the resource manager hashes its first mod (the load_fixes.h hash hooks; without them:
// the first game tick; hard cap 300 s) a probe thread samples the MAIN thread (the process's oldest thread, which is the
// engine's server thread) every 50 ms: suspend, walk its native stack with our own .pdata lookup over every loaded
// module, resume. Nothing is allocated, locked or logged while the thread is frozen. Its CPU time is read at every
// sample (blocked vs busy).
// The engine imports that can block for long are timed through stonehearthd.dll's import table while the window is
// open: CreateFileW, ReadFile, FindFirstFile*, GetFileAttributes*, getaddrinfo, GetAdaptersInfo. A single call
// >= 200 ms is logged with its file / host. After the window the wrappers only pass the call through (one flag test).
// Output: start_probe.tsv (stacks by samples, module!export or engine RVA per frame; a per-second timeline with the
// main thread's CPU ms and its most frequent stack) and a summary in hook.log. Measurement only: no behaviour change.

struct StpMod { uint64_t base, end; const RUNTIME_FUNCTION* rf; uint32_t n; char name[48]; };
static StpMod g_stpMods[160]; static int g_stpModN;          // written and read by the probe thread only
static volatile bool g_stpOn;                               // window open: the import wrappers time their calls
static volatile LONG64 g_stpFirstHashQpc;                   // QPC of the first mod hash (load_fixes.h), 0 = not yet
static const double kStpSlowMs = 200.0;

static void stp_note_first_hash() {                         // load_fixes.h: every mod hash (cheap after the first)
    if (g_stpFirstHashQpc) return;
    LARGE_INTEGER q; QueryPerformanceCounter(&q);
    InterlockedCompareExchange64(&g_stpFirstHashQpc, q.QuadPart, 0);
}

static void stp_add_module_seh(HMODULE m, StpMod* p, bool* ok) {
    *ok = false;
    __try {
        const uint8_t* b = (const uint8_t*)m;
        auto nt = (const IMAGE_NT_HEADERS64*)(b + ((const IMAGE_DOS_HEADER*)b)->e_lfanew);
        const IMAGE_DATA_DIRECTORY& d = nt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_EXCEPTION];
        p->base = (uint64_t)m; p->end = p->base + nt->OptionalHeader.SizeOfImage;
        p->rf = d.VirtualAddress ? (const RUNTIME_FUNCTION*)(b + d.VirtualAddress) : nullptr;
        p->n = d.VirtualAddress ? d.Size / sizeof(RUNTIME_FUNCTION) : 0;
        *ok = true;
    } __except (EXCEPTION_EXECUTE_HANDLER) {}
}
static void stp_refresh_modules() {                         // never while the main thread is frozen (loader lock)
    HMODULE mods[512]; DWORD need = 0;
    if (!EnumProcessModules(GetCurrentProcess(), mods, sizeof(mods), &need)) return;
    int cnt = (int)(need / sizeof(HMODULE)); if (cnt > 512) cnt = 512;
    for (int i = 0; i < cnt && g_stpModN < 160; i++) {
        bool known = false;
        for (int k = 0; k < g_stpModN; k++) if (g_stpMods[k].base == (uint64_t)mods[i]) { known = true; break; }
        if (known) continue;
        StpMod p{}; bool ok;
        stp_add_module_seh(mods[i], &p, &ok);
        if (!ok) continue;
        if (!GetModuleBaseNameA(GetCurrentProcess(), mods[i], p.name, sizeof(p.name))) strcpy_s(p.name, "?");
        g_stpMods[g_stpModN++] = p;
    }
}
static const RUNTIME_FUNCTION* stp_lookup(uint64_t pc, int* mod) {
    for (int i = 0; i < g_stpModN; i++) {
        const StpMod& p = g_stpMods[i];
        if (pc < p.base || pc >= p.end) continue;
        *mod = i;
        if (!p.rf) return nullptr;
        uint32_t r = (uint32_t)(pc - p.base), lo = 0, hi = p.n;
        while (lo < hi) {
            uint32_t mid = (lo + hi) / 2;
            if (r < p.rf[mid].BeginAddress) hi = mid; else if (r >= p.rf[mid].EndAddress) lo = mid + 1; else return &p.rf[mid];
        }
        return nullptr;
    }
    *mod = -1; return nullptr;
}
struct StpFrame { int16_t mod; uint32_t fn; };              // fn: function entry RVA, or the raw pc RVA (leaf / no .pdata)
static const int kStpMaxFrames = 48;
static int stp_walk_seh(CONTEXT* ctx, StpFrame* out, int maxN) {   // the thread is frozen: no allocation, no locks
    int n = 0;
    __try {
        for (; n < maxN; n++) {
            uint64_t pc = ctx->Rip; if (!pc) break;
            int mod; const RUNTIME_FUNCTION* f = stp_lookup(pc, &mod);
            out[n].mod = (int16_t)mod;
            out[n].fn = f ? pd_primary(g_stpMods[mod].base, f) : (mod >= 0 ? (uint32_t)(pc - g_stpMods[mod].base) : (uint32_t)pc);
            if (mod < 0) { n++; break; }
            if (!g_stpMods[mod].rf) { n++; break; }
            if (!f) { ctx->Rip = *(uint64_t*)ctx->Rsp; ctx->Rsp += 8; continue; }   // leaf function (e.g. ntdll syscall stubs)
            void* hd; uint64_t est;
            RtlVirtualUnwind(UNW_FLAG_NHANDLER, g_stpMods[mod].base, pc, (PRUNTIME_FUNCTION)f, ctx, &hd, &est, nullptr);
        }
    } __except (EXCEPTION_EXECUTE_HANDLER) {}
    return n;
}

// nearest export at or below an RVA (names for ntdll / kernelbase / ws2_32 / steam frames); after the window only
static bool stp_export_seh(uint64_t base, uint32_t rva, char* out, size_t cap) {   // plain buffers only (SEH)
    __try {
        const uint8_t* b = (const uint8_t*)base;
        auto nt = (const IMAGE_NT_HEADERS64*)(b + ((const IMAGE_DOS_HEADER*)b)->e_lfanew);
        const IMAGE_DATA_DIRECTORY& d = nt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_EXPORT];
        if (!d.VirtualAddress) return false;
        auto ed = (const IMAGE_EXPORT_DIRECTORY*)(b + d.VirtualAddress);
        auto fns = (const uint32_t*)(b + ed->AddressOfFunctions);
        auto names = (const uint32_t*)(b + ed->AddressOfNames);
        auto ords = (const uint16_t*)(b + ed->AddressOfNameOrdinals);
        const char* bestName = nullptr; uint32_t bestRva = 0;
        for (uint32_t i = 0; i < ed->NumberOfNames; i++) {
            uint32_t f = fns[ords[i]];
            if (f >= d.VirtualAddress && f < d.VirtualAddress + d.Size) continue;   // forwarder
            if (f <= rva && f >= bestRva) { bestRva = f; bestName = (const char*)(b + names[i]); }
        }
        if (!bestName || rva - bestRva >= 0x10000) return false;
        sprintf_s(out, cap, "%s+%X", bestName, rva - bestRva);
        return true;
    } __except (EXCEPTION_EXECUTE_HANDLER) { return false; }
}
static std::string stp_frame_name(const StpFrame& f) {
    char t[240], e[180];
    if (f.mod < 0 || f.mod >= g_stpModN) { sprintf_s(t, "?%X", f.fn); return t; }
    const StpMod& m = g_stpMods[f.mod];
    if (m.base == (uint64_t)g_engBase) { sprintf_s(t, "engine!%X", f.fn); return t; }   // Ghidra RVA (decompiled_named)
    if (stp_export_seh(m.base, f.fn, e, sizeof(e))) sprintf_s(t, "%s!%s", m.name, e); else sprintf_s(t, "%s+%X", m.name, f.fn);
    return t;
}

// ---- import wrappers (stonehearthd.dll IAT) ----
enum { STPA_CREATE, STPA_READ, STPA_FIND, STPA_ATTR, STPA_DNS, STPA_ADAPT, STPA_N };
static const char* const kStpApi[STPA_N] = { "CreateFileW", "ReadFile", "FindFirstFile*", "GetFileAttributes*", "getaddrinfo", "GetAdaptersInfo" };
static volatile LONG64 g_stpCalls[STPA_N], g_stpTicks[STPA_N], g_stpMax[STPA_N], g_stpSlow[STPA_N];
static int64_t stp_qpc() { LARGE_INTEGER q; QueryPerformanceCounter(&q); return q.QuadPart; }
static double stp_done(int api, int64_t t0) {
    int64_t d = stp_qpc() - t0;
    InterlockedIncrement64(&g_stpCalls[api]); InterlockedAdd64(&g_stpTicks[api], d);
    for (LONG64 m = g_stpMax[api]; d > m; m = g_stpMax[api]) if (InterlockedCompareExchange64(&g_stpMax[api], d, m) == m) break;
    double ms = ticks_to_ms(d);
    if (ms >= kStpSlowMs) InterlockedIncrement64(&g_stpSlow[api]);
    return ms;
}
typedef HANDLE (WINAPI* stp_CreateFileW_t)(LPCWSTR, DWORD, DWORD, LPSECURITY_ATTRIBUTES, DWORD, DWORD, HANDLE);
typedef BOOL (WINAPI* stp_ReadFile_t)(HANDLE, LPVOID, DWORD, LPDWORD, LPOVERLAPPED);
typedef HANDLE (WINAPI* stp_FindFirstFileW_t)(LPCWSTR, LPWIN32_FIND_DATAW);
typedef HANDLE (WINAPI* stp_FindFirstFileExW_t)(LPCWSTR, FINDEX_INFO_LEVELS, LPVOID, FINDEX_SEARCH_OPS, LPVOID, DWORD);
typedef HANDLE (WINAPI* stp_FindFirstFileExA_t)(LPCSTR, FINDEX_INFO_LEVELS, LPVOID, FINDEX_SEARCH_OPS, LPVOID, DWORD);
typedef DWORD (WINAPI* stp_GetFileAttributesW_t)(LPCWSTR);
typedef BOOL (WINAPI* stp_GetFileAttributesExW_t)(LPCWSTR, GET_FILEEX_INFO_LEVELS, LPVOID);
typedef int (WINAPI* stp_getaddrinfo_t)(const char*, const char*, const void*, void**);
typedef ULONG (WINAPI* stp_GetAdaptersInfo_t)(void*, PULONG);
static stp_CreateFileW_t p_stpCreateFileW; static stp_ReadFile_t p_stpReadFile; static stp_FindFirstFileW_t p_stpFindFirstFileW;
static stp_FindFirstFileExW_t p_stpFindFirstFileExW; static stp_FindFirstFileExA_t p_stpFindFirstFileExA;
static stp_GetFileAttributesW_t p_stpGetFileAttributesW; static stp_GetFileAttributesExW_t p_stpGetFileAttributesExW;
static stp_getaddrinfo_t p_stpGetaddrinfo; static stp_GetAdaptersInfo_t p_stpGetAdaptersInfo;

static HANDLE WINAPI stp_CreateFileW(LPCWSTR n, DWORD a, DWORD s, LPSECURITY_ATTRIBUTES sa, DWORD c, DWORD f, HANDLE t) {
    if (!g_stpOn) return p_stpCreateFileW(n, a, s, sa, c, f, t);
    int64_t t0 = stp_qpc(); HANDLE h = p_stpCreateFileW(n, a, s, sa, c, f, t); DWORD e = GetLastError();
    double ms = stp_done(STPA_CREATE, t0);
    if (ms >= kStpSlowMs) logf("start probe: SLOW CreateFileW %.0f ms (thread %lu, %s, access %lX): %ls", ms, GetCurrentThreadId(),
                              h == INVALID_HANDLE_VALUE ? "failed" : "ok", a, n ? n : L"(null)");
    SetLastError(e); return h;
}
static BOOL WINAPI stp_ReadFile(HANDLE h, LPVOID buf, DWORD n, LPDWORD got, LPOVERLAPPED ov) {
    if (!g_stpOn) return p_stpReadFile(h, buf, n, got, ov);
    int64_t t0 = stp_qpc(); BOOL r = p_stpReadFile(h, buf, n, got, ov); DWORD e = GetLastError();
    double ms = stp_done(STPA_READ, t0);
    if (ms >= kStpSlowMs) {
        wchar_t path[MAX_PATH] = L"?";
        if (!GetFinalPathNameByHandleW(h, path, MAX_PATH, 0)) wcscpy_s(path, L"(not a file)");
        logf("start probe: SLOW ReadFile %.0f ms (thread %lu, %lu bytes): %ls", ms, GetCurrentThreadId(), n, path);
    }
    SetLastError(e); return r;
}
static HANDLE WINAPI stp_FindFirstFileW(LPCWSTR n, LPWIN32_FIND_DATAW d) {
    if (!g_stpOn) return p_stpFindFirstFileW(n, d);
    int64_t t0 = stp_qpc(); HANDLE h = p_stpFindFirstFileW(n, d); DWORD e = GetLastError();
    double ms = stp_done(STPA_FIND, t0);
    if (ms >= kStpSlowMs) logf("start probe: SLOW FindFirstFileW %.0f ms (thread %lu): %ls", ms, GetCurrentThreadId(), n ? n : L"(null)");
    SetLastError(e); return h;
}
static HANDLE WINAPI stp_FindFirstFileExW(LPCWSTR n, FINDEX_INFO_LEVELS l, LPVOID d, FINDEX_SEARCH_OPS o, LPVOID f, DWORD fl) {
    if (!g_stpOn) return p_stpFindFirstFileExW(n, l, d, o, f, fl);
    int64_t t0 = stp_qpc(); HANDLE h = p_stpFindFirstFileExW(n, l, d, o, f, fl); DWORD e = GetLastError();
    double ms = stp_done(STPA_FIND, t0);
    if (ms >= kStpSlowMs) logf("start probe: SLOW FindFirstFileExW %.0f ms (thread %lu): %ls", ms, GetCurrentThreadId(), n ? n : L"(null)");
    SetLastError(e); return h;
}
static HANDLE WINAPI stp_FindFirstFileExA(LPCSTR n, FINDEX_INFO_LEVELS l, LPVOID d, FINDEX_SEARCH_OPS o, LPVOID f, DWORD fl) {
    if (!g_stpOn) return p_stpFindFirstFileExA(n, l, d, o, f, fl);
    int64_t t0 = stp_qpc(); HANDLE h = p_stpFindFirstFileExA(n, l, d, o, f, fl); DWORD e = GetLastError();
    double ms = stp_done(STPA_FIND, t0);
    if (ms >= kStpSlowMs) logf("start probe: SLOW FindFirstFileExA %.0f ms (thread %lu): %s", ms, GetCurrentThreadId(), n ? n : "(null)");
    SetLastError(e); return h;
}
static DWORD WINAPI stp_GetFileAttributesW(LPCWSTR n) {
    if (!g_stpOn) return p_stpGetFileAttributesW(n);
    int64_t t0 = stp_qpc(); DWORD r = p_stpGetFileAttributesW(n); DWORD e = GetLastError();
    double ms = stp_done(STPA_ATTR, t0);
    if (ms >= kStpSlowMs) logf("start probe: SLOW GetFileAttributesW %.0f ms (thread %lu): %ls", ms, GetCurrentThreadId(), n ? n : L"(null)");
    SetLastError(e); return r;
}
static BOOL WINAPI stp_GetFileAttributesExW(LPCWSTR n, GET_FILEEX_INFO_LEVELS l, LPVOID d) {
    if (!g_stpOn) return p_stpGetFileAttributesExW(n, l, d);
    int64_t t0 = stp_qpc(); BOOL r = p_stpGetFileAttributesExW(n, l, d); DWORD e = GetLastError();
    double ms = stp_done(STPA_ATTR, t0);
    if (ms >= kStpSlowMs) logf("start probe: SLOW GetFileAttributesExW %.0f ms (thread %lu): %ls", ms, GetCurrentThreadId(), n ? n : L"(null)");
    SetLastError(e); return r;
}
static int WINAPI stp_getaddrinfo(const char* node, const char* svc, const void* hints, void** res) {
    if (!g_stpOn) return p_stpGetaddrinfo(node, svc, hints, res);
    int64_t t0 = stp_qpc(); int r = p_stpGetaddrinfo(node, svc, hints, res); DWORD e = GetLastError();
    double ms = stp_done(STPA_DNS, t0);
    logf("start probe: getaddrinfo %.0f ms (thread %lu, result %d): %s:%s", ms, GetCurrentThreadId(), r, node ? node : "(null)", svc ? svc : "");
    SetLastError(e); return r;
}
static ULONG WINAPI stp_GetAdaptersInfo(void* info, PULONG len) {
    if (!g_stpOn) return p_stpGetAdaptersInfo(info, len);
    int64_t t0 = stp_qpc(); ULONG r = p_stpGetAdaptersInfo(info, len); DWORD e = GetLastError();
    double ms = stp_done(STPA_ADAPT, t0);
    logf("start probe: GetAdaptersInfo %.0f ms (thread %lu, result %lu)", ms, GetCurrentThreadId(), r);
    SetLastError(e); return r;
}

static DWORD stp_find_main_thread() {                       // the oldest thread of the process
    DWORD pid = GetCurrentProcessId(), best = 0; uint64_t bestT = ~0ull;
    HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPTHREAD, 0);
    if (snap == INVALID_HANDLE_VALUE) return 0;
    THREADENTRY32 te = { sizeof(te) };
    for (BOOL b = Thread32First(snap, &te); b; b = Thread32Next(snap, &te)) {
        if (te.th32OwnerProcessID != pid) continue;
        HANDLE h = OpenThread(THREAD_QUERY_LIMITED_INFORMATION, FALSE, te.th32ThreadID);
        if (!h) continue;
        FILETIME c, x, k, u;
        if (GetThreadTimes(h, &c, &x, &k, &u)) {
            uint64_t t = (uint64_t)c.dwHighDateTime << 32 | c.dwLowDateTime;
            if (t < bestT) { bestT = t; best = te.th32ThreadID; }
        }
        CloseHandle(h);
    }
    CloseHandle(snap);
    return best;
}

struct StpStack { uint32_t id = 0, samples = 0; double first = 0, last = 0; double cpuMs = 0; };
static DWORD WINAPI start_probe_thread(LPVOID) {
    const DWORD mainTid = stp_find_main_thread();
    HANDLE th = mainTid ? OpenThread(THREAD_SUSPEND_RESUME | THREAD_GET_CONTEXT | THREAD_QUERY_INFORMATION, FALSE, mainTid) : nullptr;
    if (!th) { g_stpOn = false; logf("start probe: main thread not found / OpenThread failed (%lu)", GetLastError()); return 0; }
    const double t0 = ms_since_start();
    logf("start probe: sampling main thread %lu every 50 ms until 2 s after the first mod hash (cap 300 s)", mainTid);
    stp_refresh_modules();
    std::unordered_map<std::string, StpStack> stacks; std::vector<std::string> byId;
    std::vector<std::pair<uint32_t, uint32_t>> timeline;   // (t_ms since probe start, stack id)
    std::vector<double> cpuPerSec;
    auto cpuNow = [&]() -> double { FILETIME c, x, k, u; if (!GetThreadTimes(th, &c, &x, &k, &u)) return 0;
        return (((uint64_t)k.dwHighDateTime << 32 | k.dwLowDateTime) + ((uint64_t)u.dwHighDateTime << 32 | u.dwLowDateTime)) / 10000.0; };
    double lastCpu = cpuNow(), cpuAtHash = -1, hashT = -1;
    StpFrame fr[kStpMaxFrames];
    const char* why = "cap 300 s";
    for (int k = 0;; k++) {
        Sleep(50);
        double now = ms_since_start() - t0;
        if (k % 20 == 0) stp_refresh_modules();
        DWORD code = 0;
        if (GetExitCodeThread(th, &code) && code != STILL_ACTIVE) { why = "main thread exited"; break; }
        int n = 0;
        if (SuspendThread(th) != (DWORD)-1) {
            CONTEXT ctx; ctx.ContextFlags = CONTEXT_FULL;
            if (GetThreadContext(th, &ctx)) n = stp_walk_seh(&ctx, fr, kStpMaxFrames);
            ResumeThread(th);
        }
        double cpu = cpuNow(), dcpu = cpu - lastCpu; lastCpu = cpu;
        size_t sec = (size_t)(now / 1000.0);
        if (cpuPerSec.size() <= sec) cpuPerSec.resize(sec + 1, 0.0);
        cpuPerSec[sec] += dcpu;
        if (n > 0) {
            std::string key((const char*)fr, n * sizeof(StpFrame));
            auto it = stacks.find(key);
            if (it == stacks.end()) {
                StpStack s; s.id = (uint32_t)byId.size(); s.first = now; it = stacks.emplace(key, s).first; byId.push_back(key);
            }
            it->second.samples++; it->second.last = now; it->second.cpuMs += dcpu;
            timeline.push_back({ (uint32_t)now, it->second.id });
        }
        LONG64 hq = g_stpFirstHashQpc;
        if (hq && hashT < 0) { hashT = ticks_to_ms(hq - g_qpc0.QuadPart) - t0; cpuAtHash = cpu; }
        if (hashT >= 0 && now - hashT >= 2000) { why = "2 s after the first mod hash"; break; }
        if (g_phase.gameTicks > 0) { why = "first game tick"; break; }
        if (now >= 300000) break;
    }
    g_stpOn = false;
    double end = ms_since_start() - t0;
    CloseHandle(th);

    // ---- report
    std::vector<const std::pair<const std::string, StpStack>*> v;
    for (auto& e : stacks) v.push_back(&e);
    std::sort(v.begin(), v.end(), [](auto a, auto b) { return a->second.samples > b->second.samples; });
    uint64_t total = timeline.size();
    auto frames = [](const std::string& key) { return std::make_pair((const StpFrame*)key.data(), (int)(key.size() / sizeof(StpFrame))); };
    auto leafText = [&](const std::string& key, int depth) {   // first `depth` frames, leaf first
        auto fv = frames(key); std::string s;
        for (int i = 0; i < fv.second && i < depth; i++) { if (i) s += " < "; s += stp_frame_name(fv.first[i]); }
        return s;
    };
    FILE* f = open_run_file(L"start_probe.tsv", L"w");
    if (f) {
        fprintf(f, "# start probe: main thread %lu, probe window %.1f s (%s), first mod hash at %.1f s after probe start (hook init), %llu samples\n",
                mainTid, end / 1000.0, why, hashT / 1000.0, (unsigned long long)total);
        fprintf(f, "# main-thread CPU: %.0f ms before the first mod hash, %.0f ms in the whole window\n", cpuAtHash >= 0 ? cpuAtHash : lastCpu, lastCpu);
        fprintf(f, "# imports while the window was open: api, calls, total ms, max ms, calls >= %.0f ms\n", kStpSlowMs);
        for (int a = 0; a < STPA_N; a++)
            fprintf(f, "#   %s\t%lld\t%.1f\t%.1f\t%lld\n", kStpApi[a], (long long)g_stpCalls[a], ticks_to_ms(g_stpTicks[a]), ticks_to_ms(g_stpMax[a]), (long long)g_stpSlow[a]);
        fprintf(f, "stack\tsamples\tpct\tfirst_s\tlast_s\tcpu_ms\tframes (leaf first)\n");
        for (auto* e : v) {
            const StpStack& s = e->second;
            auto fv = frames(e->first);
            fprintf(f, "%u\t%u\t%.1f\t%.2f\t%.2f\t%.0f\t", s.id, s.samples, total ? 100.0 * s.samples / total : 0.0, s.first / 1000.0, s.last / 1000.0, s.cpuMs);
            for (int i = 0; i < fv.second; i++) fprintf(f, "%s%s", i ? " < " : "", stp_frame_name(fv.first[i]).c_str());
            fputc('\n', f);
        }
        fprintf(f, "\nsecond\tmain_cpu_ms\tsamples\ttop_stack\ttop_samples\n");
        size_t ti = 0;
        for (size_t sec = 0; sec < cpuPerSec.size(); sec++) {
            std::unordered_map<uint32_t, uint32_t> cnt; uint32_t ns = 0;
            for (; ti < timeline.size() && timeline[ti].first < (sec + 1) * 1000; ti++) { cnt[timeline[ti].second]++; ns++; }
            uint32_t top = 0, topN = 0; for (auto& c : cnt) if (c.second > topN) { topN = c.second; top = c.first; }
            fprintf(f, "%zu\t%.0f\t%u\t%d\t%u\n", sec, cpuPerSec[sec], ns, ns ? (int)top : -1, topN);
        }
        fprintf(f, "\nmodules\n");
        for (int i = 0; i < g_stpModN; i++) fprintf(f, "%d\t%llX\t%llX\t%s\n", i, (unsigned long long)g_stpMods[i].base,
                                                  (unsigned long long)(g_stpMods[i].end - g_stpMods[i].base), g_stpMods[i].name);
        fclose(f);
    }
    logf("start probe: window %.1f s (%s); first mod hash %.1f s after hook init; main thread CPU %.0f ms until then; %llu samples, %zu stacks -> start_probe.tsv",
         end / 1000.0, why, hashT / 1000.0, cpuAtHash >= 0 ? cpuAtHash : lastCpu, (unsigned long long)total, stacks.size());
    for (int a = 0; a < STPA_N; a++)
        if (g_stpCalls[a]) logf("start probe:   %-18s %6lld calls, %8.1f ms total, max %7.1f ms, %lld >= %.0f ms", kStpApi[a], (long long)g_stpCalls[a],
                               ticks_to_ms(g_stpTicks[a]), ticks_to_ms(g_stpMax[a]), (long long)g_stpSlow[a], kStpSlowMs);
    for (size_t i = 0; i < v.size() && i < 3; i++)
        logf("start probe:   top %zu: %u samples (%.1f s, %.0f ms CPU): %s", i + 1, v[i]->second.samples, v[i]->second.samples * 0.05,
             v[i]->second.cpuMs, leafText(v[i]->first, 12).c_str());
    return 0;
}

static void start_probe_install(HMODULE eng) {             // init_thread, right after the engine build check
    int ok = 0;
    ok += patch_iat(eng, "KERNEL32.dll", "CreateFileW", (void*)stp_CreateFileW, (void**)&p_stpCreateFileW);
    ok += patch_iat(eng, "KERNEL32.dll", "ReadFile", (void*)stp_ReadFile, (void**)&p_stpReadFile);
    ok += patch_iat(eng, "KERNEL32.dll", "FindFirstFileW", (void*)stp_FindFirstFileW, (void**)&p_stpFindFirstFileW);
    ok += patch_iat(eng, "KERNEL32.dll", "FindFirstFileExW", (void*)stp_FindFirstFileExW, (void**)&p_stpFindFirstFileExW);
    ok += patch_iat(eng, "KERNEL32.dll", "FindFirstFileExA", (void*)stp_FindFirstFileExA, (void**)&p_stpFindFirstFileExA);
    ok += patch_iat(eng, "KERNEL32.dll", "GetFileAttributesW", (void*)stp_GetFileAttributesW, (void**)&p_stpGetFileAttributesW);
    ok += patch_iat(eng, "KERNEL32.dll", "GetFileAttributesExW", (void*)stp_GetFileAttributesExW, (void**)&p_stpGetFileAttributesExW);
    ok += patch_iat(eng, "WS2_32.dll", "getaddrinfo", (void*)stp_getaddrinfo, (void**)&p_stpGetaddrinfo);
    ok += patch_iat(eng, "IPHLPAPI.DLL", "GetAdaptersInfo", (void*)stp_GetAdaptersInfo, (void**)&p_stpGetAdaptersInfo);
    g_stpOn = true;
    logf("start probe (start_probe=1): %d of 9 engine imports timed, main-thread sampler starting", ok);
    CloseHandle(CreateThread(nullptr, 0, start_probe_thread, nullptr, 0, nullptr));
}
