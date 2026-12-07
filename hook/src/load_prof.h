// load_prof.h - load-time profiler (load_prof=N; docs\load_time.md). Included by stonehearth_expanded.cpp after the native sampler.
//
// From hook init until N seconds after the first game tick (hard cap 900 s) the profiler thread wakes every ~2 ms and,
// one thread at a time, suspends each selected thread, walks its native stack (own .pdata lookup over every loaded module:
// no loader or heap lock is taken while a thread is frozen) and, when the stack is inside the Lua dll, reads the Lua stack
// of the lua_State that thread last passed to lua_tolstring (plain memory reads of the CallInfo chain, see lp_lua_seh),
// then resumes it. Aggregation happens only after the resume.
// Selected threads: the server and client threads always (also while they wait, so I/O and lock waits show up as
// ntdll/kernelbase leaves), plus any other thread that used >= 50 ms CPU in the last second (6 threads at most).
// Every second the CPU time of every thread of the process is written too (how many cores the load really uses).
// Output in the run folder (appended every second, readable while the game runs):
//   load_threads.tsv  t_s, thread index, tid, label, cpu_ms in that second (+ a "# wall" line mapping t_ms to clock time)
//   load_samples.tsv  t_ms, thread index, native stack id, lua stack id (0 = none)
//   load_stacks.tsv   id, frames leaf first "module_index:rva" (rva = function entry; raw pc for unknown modules)
//   load_lua.tsv      id, Lua frames top first "source:linedefined@currentline" separated by " < "
//   load_modules.tsv  index, base, size, name
// Report: tools\load_prof_report.ps1. Cost: one suspend + walk per selected thread every 2 ms (~1-2 % of the server).

struct LpMod { uint64_t base, end; const RUNTIME_FUNCTION* rf; uint32_t n; char name[64]; };
static LpMod g_lpMods[128]; static int g_lpModN;
static FILE* g_lpModFile;

static void lp_add_module_seh(HMODULE m, LpMod* p, bool* ok) {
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
static void lp_refresh_modules() {   // new modules are appended: indices stay stable
    HMODULE mods[512]; DWORD need = 0;
    if (!EnumProcessModules(GetCurrentProcess(), mods, sizeof(mods), &need)) return;
    int cnt = (int)(need / sizeof(HMODULE)); if (cnt > 512) cnt = 512;
    for (int i = 0; i < cnt && g_lpModN < 128; i++) {
        bool known = false;
        for (int k = 0; k < g_lpModN; k++) if (g_lpMods[k].base == (uint64_t)mods[i]) { known = true; break; }
        if (known) continue;
        LpMod p{}; bool ok;
        lp_add_module_seh(mods[i], &p, &ok);
        if (!ok) continue;
        if (!GetModuleBaseNameA(GetCurrentProcess(), mods[i], p.name, sizeof(p.name))) strcpy_s(p.name, "?");
        g_lpMods[g_lpModN] = p;
        if (g_lpModFile) fprintf(g_lpModFile, "%d\t%llX\t%llX\t%s\n", g_lpModN, (unsigned long long)p.base, (unsigned long long)(p.end - p.base), p.name);
        g_lpModN++;   // published after the entry is complete (only this thread reads the table)
    }
    if (g_lpModFile) fflush(g_lpModFile);
}
static const RUNTIME_FUNCTION* lp_lookup(uint64_t pc, int* mod) {
    for (int i = 0; i < g_lpModN; i++) {
        const LpMod& p = g_lpMods[i];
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
struct LpFrame { int16_t mod; uint32_t fn; };   // mod -1: unknown module, fn = low 32 bits of the pc
static const int kLpMaxFrames = 64;
static int lp_walk_seh(CONTEXT* ctx, LpFrame* out, int maxN) {
    int n = 0;
    __try {
        for (; n < maxN; n++) {
            uint64_t pc = ctx->Rip; if (!pc) break;
            int mod; const RUNTIME_FUNCTION* f = lp_lookup(pc, &mod);
            out[n].mod = (int16_t)mod;
            out[n].fn = f ? pd_primary(g_lpMods[mod].base, f) : (mod >= 0 ? (uint32_t)(pc - g_lpMods[mod].base) : (uint32_t)pc);
            if (mod < 0) { n++; break; }                      // unknown module (JIT / no unwind data): stop
            if (!g_lpMods[mod].rf) { n++; break; }            // module without .pdata
            if (!f) { ctx->Rip = *(uint64_t*)ctx->Rsp; ctx->Rsp += 8; continue; }   // leaf function
            void* hd; uint64_t est;
            RtlVirtualUnwind(UNW_FLAG_NHANDLER, g_lpMods[mod].base, pc, (PRUNTIME_FUNCTION)f, ctx, &hd, &est, nullptr);
        }
    } __except (EXCEPTION_EXECUTE_HANDLER) {}
    return n;
}

// last lua_State per thread: g_lpLTid / g_lpL, written by hk_lua_tolstring through lp_note_L (defined before it)
static uint64_t lp_L_of(DWORD tid) { for (int i = 0; i < 16; i++) if (g_lpLTid[i] == tid) return g_lpL[i]; return 0; }

// Lua stack of a FROZEN thread, read-only. Never call lua_getinfo here: its currentpc() writes ci->savedpc = L->savedpc,
// and a thread frozen inside luaD_poscall (L->ci already popped, L->savedpc not yet restored) then resumes the caller at
// the callee's pc (runs 20261118_105300 / _105520 crashed in lua-5.1.5.dll on the server thread that way).
// Layout (Lua 5.1.5, original and our source build alike: pointer fields are 8-aligned after the header):
//   lua_State: ci +0x28, savedpc +0x30, base_ci +0x50; CallInfo (0x28 bytes): func +0x08, savedpc +0x18;
//   TValue: value +0, tt +8 (LUA_TFUNCTION 6); Closure: +0x20 = Proto* (Lua) or lua_CFunction (C; told apart by the
//   pointer lying inside a loaded module, because the isC byte moved in our build: gcage byte in CommonHeader);
//   Proto: code +0x18, lineinfo +0x28, source +0x40, sizelineinfo +0x54, linedefined +0x60; TString: len +0x10, chars +0x18.
struct LpLua { char src[96]; int line, def; };
static const int kLpMaxLua = 24;
static int lp_lua_seh(uint64_t L, LpLua* out, int maxN) {
    int n = 0;
    __try {
        uint64_t ci = *(uint64_t*)(L + 0x28), baseCi = *(uint64_t*)(L + 0x50), lpc = *(uint64_t*)(L + 0x30);
        if (!ci || !baseCi || ci < baseCi || (ci - baseCi) / 0x28 > 200000) return 0;
        for (uint64_t c = ci; c > baseCi && n < maxN; c -= 0x28) {
            uint64_t func = *(uint64_t*)(c + 0x08);
            if (!func || *(int*)(func + 8) != 6) continue;
            uint64_t cl = *(uint64_t*)func; if (!cl) continue;
            uint64_t pf = *(uint64_t*)(cl + 0x20);
            LpLua& o = out[n];
            int m = -1; lp_lookup(pf, &m);
            if (m >= 0 || !pf) { strcpy_s(o.src, "[C]"); o.line = o.def = -1; n++; continue; }
            uint64_t ts = *(uint64_t*)(pf + 0x40);
            const char* s = ts ? (const char*)(ts + 0x18) : "?";
            size_t len = ts ? *(size_t*)(ts + 0x10) : 1;
            if (len && (*s == '@' || *s == '=')) { s++; len--; }
            int k = 0; for (; k < (int)sizeof(o.src) - 1 && (size_t)k < len && s[k]; k++) o.src[k] = (s[k] == '\t' || s[k] == '\n' || s[k] == '\r') ? ' ' : s[k];
            o.src[k] = 0;
            o.def = *(int*)(pf + 0x60);
            uint64_t pc = (c == ci) ? lpc : *(uint64_t*)(c + 0x18);
            uint64_t code = *(uint64_t*)(pf + 0x18), li = *(uint64_t*)(pf + 0x28);
            int sizeli = *(int*)(pf + 0x54);
            int64_t idx = (int64_t)(pc - code) / 4 - 1;
            o.line = (li && idx >= 0 && idx < sizeli) ? ((const int*)li)[idx] : -1;
            n++;
        }
    } __except (EXCEPTION_EXECUTE_HANDLER) { return -1; }
    return n;
}

typedef LONG (NTAPI* NtQIT_t)(HANDLE, int, PVOID, ULONG, PULONG);
struct LpThread { DWORD tid; HANDLE h; uint64_t lastCpu; int idx; char label[80]; bool sel; uint64_t samples; };

static DWORD WINAPI load_prof_thread(LPVOID) {
    const int afterTickS = g_feat.loadProf;
    g_lpModFile = open_run_file(L"load_modules.tsv", L"w");
    FILE* fThr = open_run_file(L"load_threads.tsv", L"w");
    FILE* fSmp = open_run_file(L"load_samples.tsv", L"w");
    FILE* fStk = open_run_file(L"load_stacks.tsv", L"w");
    FILE* fLua = open_run_file(L"load_lua.tsv", L"w");
    if (!g_lpModFile || !fThr || !fSmp || !fStk || !fLua) { logf("load profiler: cannot open output files"); return 0; }
    fprintf(g_lpModFile, "idx\tbase\tsize\tname\n");
    lp_refresh_modules();
    int luaMod = -1, hookMod = -1;
    HMODULE self = nullptr;
    GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT, (LPCWSTR)&load_prof_thread, &self);
    auto findMods = [&]() {
        HMODULE lua = GetModuleHandleW(L"lua-5.1.5.dll");
        for (int i = 0; i < g_lpModN; i++) {
            if (g_lpMods[i].base == (uint64_t)lua) luaMod = i;
            if (g_lpMods[i].base == (uint64_t)self) hookMod = i;
        }
    };
    findMods();
    NtQIT_t ntqit = (NtQIT_t)GetProcAddress(GetModuleHandleW(L"ntdll.dll"), "NtQueryInformationThread");
    {
        SYSTEMTIME st; GetLocalTime(&st);
        fprintf(fThr, "# wall %02d:%02d:%02d.%03d at t_ms %.1f\n", st.wHour, st.wMinute, st.wSecond, st.wMilliseconds, ms_since_start());
        fprintf(fThr, "t_s\tthr\ttid\tlabel\tcpu_ms\tselected\n");
        fprintf(fSmp, "t_ms\tthr\tstack\tlua\n");
        fprintf(fStk, "id\tframes\n");
        fprintf(fLua, "id\tlua\n");
    }
    timeBeginPeriod(1);
    const DWORD myTid = GetCurrentThreadId(), pid = GetCurrentProcessId();
    std::vector<LpThread> thr; thr.reserve(256);
    std::unordered_map<std::string, uint32_t> stackIds, luaIds; stackIds.reserve(1 << 16); luaIds.reserve(1 << 14);
    uint32_t nextStack = 1, nextLua = 1;
    std::vector<int> sel;
    double firstTickMs = -1, lastSecMs = -1e9;
    uint64_t total = 0, withLua = 0, luaFaults = 0;
    LpFrame fr[kLpMaxFrames]; LpLua lf[kLpMaxLua];
    logf("load profiler: ON until %d s after the first game tick (cap 900 s), %d modules with unwind data", afterTickS, g_lpModN);
    for (;;) {
        Sleep(2);
        double now = ms_since_start();
        if (now - lastSecMs >= 1000.0) {                   // once a second: modules, threads, CPU, selection, flush
            lastSecMs = now;
            lp_refresh_modules(); if (luaMod < 0 || hookMod < 0) findMods();
            HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPTHREAD, 0);
            if (snap != INVALID_HANDLE_VALUE) {
                THREADENTRY32 te; te.dwSize = sizeof(te);
                for (BOOL ok = Thread32First(snap, &te); ok; ok = Thread32Next(snap, &te)) {
                    if (te.th32OwnerProcessID != pid || te.th32ThreadID == myTid) continue;
                    bool known = false; for (auto& t : thr) if (t.tid == te.th32ThreadID) { known = true; break; }
                    if (known) continue;
                    HANDLE h = OpenThread(THREAD_SUSPEND_RESUME | THREAD_GET_CONTEXT | THREAD_QUERY_INFORMATION, FALSE, te.th32ThreadID);
                    if (!h) continue;
                    LpThread t{}; t.tid = te.th32ThreadID; t.h = h; t.idx = (int)thr.size();
                    uint64_t start = 0;
                    if (ntqit) ntqit(h, 9 /* ThreadQuerySetWin32StartAddress */, &start, sizeof(start), nullptr);
                    int m = -1; lp_lookup(start, &m);
                    if (m >= 0) sprintf_s(t.label, "%s+%llX", g_lpMods[m].name, (unsigned long long)(start - g_lpMods[m].base));
                    else sprintf_s(t.label, "%llX", (unsigned long long)start);
                    if (m >= 0 && m == hookMod) strcat_s(t.label, " (hook)");
                    FILETIME a, b, k, u;
                    if (GetThreadTimes(h, &a, &b, &k, &u)) t.lastCpu = ((uint64_t)k.dwHighDateTime << 32 | k.dwLowDateTime) + ((uint64_t)u.dwHighDateTime << 32 | u.dwLowDateTime);
                    thr.push_back(t);
                }
                CloseHandle(snap);
            }
            std::vector<std::pair<uint64_t, int>> busy;
            for (auto& t : thr) {
                if (!t.h) continue;
                FILETIME a, b, k, u; DWORD code = 0;
                if (GetExitCodeThread(t.h, &code) && code != STILL_ACTIVE) { CloseHandle(t.h); t.h = nullptr; t.sel = false; continue; }
                if (!GetThreadTimes(t.h, &a, &b, &k, &u)) continue;
                uint64_t cpu = ((uint64_t)k.dwHighDateTime << 32 | k.dwLowDateTime) + ((uint64_t)u.dwHighDateTime << 32 | u.dwLowDateTime);
                uint64_t d = cpu - t.lastCpu; t.lastCpu = cpu;
                bool isServer = t.tid == g_serverTid, isClient = g_clientTid && t.tid == g_clientTid;
                if (isServer && strncmp(t.label, "server", 6)) { char l[80]; sprintf_s(l, "server %s", t.label); strcpy_s(t.label, l); }
                if (isClient && strncmp(t.label, "client", 6)) { char l[80]; sprintf_s(l, "client %s", t.label); strcpy_s(t.label, l); }
                t.sel = isServer || isClient;
                bool hookThread = strstr(t.label, "(hook)") != nullptr;
                if (!t.sel && !hookThread && d >= 500000) busy.push_back({ d, t.idx });   // >= 50 ms CPU (100 ns units)
                if (d >= 10000) fprintf(fThr, "%.0f\t%d\t%lu\t%s\t%.1f\t%d\n", now / 1000.0, t.idx, t.tid, t.label, d / 10000.0, t.sel || 0);
            }
            std::sort(busy.begin(), busy.end(), [](const std::pair<uint64_t, int>& a, const std::pair<uint64_t, int>& b) { return a.first > b.first; });
            sel.clear();
            for (auto& t : thr) if (t.sel && t.h) sel.push_back(t.idx);
            for (auto& bz : busy) { if (sel.size() >= 6) break; thr[bz.second].sel = true; sel.push_back(bz.second); }
            fflush(fThr); fflush(fSmp); fflush(fStk); fflush(fLua);
            if (firstTickMs < 0 && g_phase.gameTicks > 0) { firstTickMs = now; logf("load profiler: first game tick at t %.1f s", now / 1000.0); }
            if ((firstTickMs >= 0 && now - firstTickMs >= afterTickS * 1000.0) || now >= 900000.0) break;
        }
        for (int si : sel) {
            LpThread& t = thr[si];
            if (!t.h) continue;
            int n = 0, nl = 0;
            if (SuspendThread(t.h) == (DWORD)-1) continue;
            CONTEXT ctx; ctx.ContextFlags = CONTEXT_FULL;
            if (GetThreadContext(t.h, &ctx)) n = lp_walk_seh(&ctx, fr, kLpMaxFrames);
            bool inLua = false;
            if (luaMod >= 0) for (int i = 0; i < n; i++) if (fr[i].mod == luaMod) { inLua = true; break; }
            if (inLua) { uint64_t L = lp_L_of(t.tid); if (L) nl = lp_lua_seh(L, lf, kLpMaxLua); }
            ResumeThread(t.h);
            if (n <= 0) continue;
            total++; t.samples++;
            std::string key((const char*)fr, n * sizeof(LpFrame));
            uint32_t sid;
            auto it = stackIds.find(key);
            if (it != stackIds.end()) sid = it->second;
            else {
                sid = nextStack++; stackIds.emplace(std::move(key), sid);
                fprintf(fStk, "%u\t", sid);
                for (int i = 0; i < n; i++) fprintf(fStk, "%s%d:%X", i ? "," : "", fr[i].mod, fr[i].fn);
                fputc('\n', fStk);
            }
            uint32_t lid = 0;
            if (nl < 0) luaFaults++;
            if (nl > 0) {
                withLua++;
                char buf[kLpMaxLua * 120]; size_t pos = 0; buf[0] = 0;
                for (int i = 0; i < nl && pos < sizeof(buf) - 130; i++) {
                    int w = sprintf_s(buf + pos, sizeof(buf) - pos, "%s%s:%d@%d", i ? " < " : "", lf[i].src, lf[i].def, lf[i].line);
                    if (w < 0) break; pos += (size_t)w;
                }
                std::string lk(buf, pos);
                auto jt = luaIds.find(lk);
                if (jt != luaIds.end()) lid = jt->second;
                else { lid = nextLua++; fprintf(fLua, "%u\t%s\n", lid, buf); luaIds.emplace(std::move(lk), lid); }
            }
            fprintf(fSmp, "%.0f\t%d\t%u\t%u\n", now, si, sid, lid);
        }
    }
    timeEndPeriod(1);
    fflush(fThr); fclose(fSmp); fclose(fStk); fclose(fLua); fclose(g_lpModFile); g_lpModFile = nullptr;
    fprintf(fThr, "# done at t_ms %.1f: %llu samples, %llu with a Lua stack, %llu Lua-walk faults, %u stacks, %u Lua stacks\n", ms_since_start(),
            (unsigned long long)total, (unsigned long long)withLua, (unsigned long long)luaFaults, nextStack - 1, nextLua - 1);
    fclose(fThr);
    for (auto& t : thr) if (t.h) CloseHandle(t.h);
    g_lpOn = false;
    logf("load profiler: done, %llu samples (%llu with a Lua stack, %llu Lua-walk faults), %u native stacks, %u Lua stacks",
         (unsigned long long)total, (unsigned long long)withLua, (unsigned long long)luaFaults, nextStack - 1, nextLua - 1);
    return 0;
}
