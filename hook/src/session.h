// session.h - session_file=1 (default on; player mode only): <game>\stonehearth_expanded\session.json, the game side of the launcher's
// "the last game ended unexpectedly" check (docs\launcher_design.md section 17; launcher\src\ReportData.cs
// LastRun.Check reads it at the next start and matches "pid" with its own last_run.json):
//   {"pid":N,"state":"running|exited|crashed","heartbeat":<unix s>,"phase":"menu|world","code":null|"0xXXXXXXXX"}
// - "running" at hook init, then every 30 s (heartbeat) and at once when the first game tick runs (phase "world"; it
//   stays "world" for the rest of the session).
// - "exited": the game's own ends both call TerminateProcess on themselves (decompile: radiant:exit 0x1C9A40 ->
//   TerminateProcess(self, 0); window closed 0x885F00 "window closed.  exiting process" -> TerminateProcess(self, 1)), so
//   no DLL_PROCESS_DETACH ever comes for them. We wrap the engine's TerminateProcess import: a self-termination with an
//   ordinary code writes "exited"; one with an NTSTATUS error code (>= 0xC0000000: the CRT's fail-fast paths in the same
//   DLL, security check failure 0xC0000409 / invalid parameter 0xC0000417, which bypass every exception filter) writes
//   "crashed" + that code. Also "exited" on DLL_PROCESS_DETACH with lpReserved != NULL (ExitProcess).
// - "crashed" + the exception code from our unhandled-exception filter. It writes the file, then chains to the filter
//   that was installed before it and returns its answer (no previous filter: EXCEPTION_CONTINUE_SEARCH), so the crash
//   goes on exactly as without us (WER, dump, exit code). A re-entry (a later filter that chains back to us) returns
//   EXCEPTION_CONTINUE_SEARCH at once. If something installs its own top-level filter after us (Breakpad, only with the
//   game's enable_analytics), ours is not called and the launcher falls back to Windows' crash record.
// - Every write: <name>.tmp, then rename onto session.json (heartbeats: session.json.tmp; the final exit / crash write:
//   session.json.ftmp, so a heartbeat in flight can never mix into it). The exit / crash path allocates nothing: the
//   file is written with ntdll's NtCreateFile / NtWriteFile / NtSetInformationFile(FileRenameInformation) / NtClose on
//   NT paths and rename blocks built at init (Win32 file calls convert DOS paths on the process heap), the text is
//   formatted into a static buffer, the first final state wins.
// - A kill (Task Manager, a debugger, power loss) leaves "running" with an old heartbeat: the launcher reads that as an
//   unexpected end too.
// - The crash write also says WHERE (GitHub issue 8: the report had no crash location, and Windows' crash record was
//   missing): after "code" come
//     "where":"<module>+0x<offset>"  the faulting instruction (a fail-fast: the first caller outside our own module)
//     "access":"read|write|execute","addr":"0x..."   for an access violation / in-page error: what it touched
//     "thread":"server|render|other"  (g_threadRole, set by the hook)
//     "hook":"<our version>"           (g_version)
//     "stack":["<module>+0x<offset>", ...]  up to kFrames frames, unwound with the modules' x64 unwind data
//   Module names: the file names noted at start() (the exe, ntdll, kernelbase, the modules the hook adds), else the
//   module's export-directory name (late-loaded modules such as GPU drivers), else "module_<timestamp>". Only module
//   names and offsets: no paths, nothing personal. A stack overflow (0xC00000FD) gets only "where" and the thread (no
//   stack walk on an exhausted stack). The unwind runs under __try: a broken stack ends the list, never the write.
// Self-contained for the offline test (hook\test\session_test.cpp); the engine import patch is outside, in the hook.
#pragma once
#include <windows.h>
#include <cstddef>
#include <cwchar>
#include <cstdio>

namespace sess {

struct UStr { USHORT Length, MaximumLength; PWSTR Buffer; };
struct ObjAttr { ULONG Length; HANDLE RootDirectory; UStr* ObjectName; ULONG Attributes; PVOID SecurityDescriptor; PVOID SecurityQualityOfService; };
struct Iosb { union { LONG Status; PVOID Pointer; }; ULONG_PTR Information; };
struct RenameInfo { union { BOOLEAN ReplaceIfExists; ULONG Flags; }; HANDLE RootDirectory; ULONG FileNameLength; WCHAR FileName[1100]; };
typedef LONG (NTAPI* NtCreateFile_t)(HANDLE*, ACCESS_MASK, ObjAttr*, Iosb*, LARGE_INTEGER*, ULONG, ULONG, ULONG, ULONG, PVOID, ULONG);
typedef LONG (NTAPI* NtWriteFile_t)(HANDLE, HANDLE, PVOID, PVOID, Iosb*, const void*, ULONG, LARGE_INTEGER*, ULONG*);
typedef LONG (NTAPI* NtSetInformationFile_t)(HANDLE, Iosb*, PVOID, ULONG, ULONG);
typedef LONG (NTAPI* NtClose_t)(HANDLE);
typedef BOOL (WINAPI* TerminateProcess_t)(HANDLE, UINT);

struct Target { WCHAR tmp[1100]; UStr us; RenameInfo ren; ULONG renSize; };
static NtCreateFile_t pNtCreateFile;
static NtWriteFile_t pNtWriteFile;
static NtSetInformationFile_t pNtSetInformationFile;
static NtClose_t pNtClose;
static Target g_beatT, g_finalT;                     // session.json.tmp (heartbeats), session.json.ftmp (exit / crash)
static char g_beatBuf[256], g_finalBuf[2048];
static volatile LONG g_on, g_final, g_lock, g_inFilter, g_world;
static volatile LONG g_writes, g_writeFails;
static DWORD g_pid;
static DWORD g_beatMs = 30000, g_pollMs = 1000;     // the offline test shortens these
static bool (*g_isWorld)() = nullptr;                // the hook: the first game tick has run
static void (*g_log)(const char* msg) = nullptr;
static LPTOP_LEVEL_EXCEPTION_FILTER volatile g_prev;
static TerminateProcess_t g_realTerminate = TerminateProcess;   // the hook replaces it with the engine import's old value
// the crash location (see the top): set by the hook before start()
static const char* (*g_threadRole)(DWORD tid) = nullptr;     // "server" / "render" / "other"
static const char* g_version = nullptr;                      // our version (SHEXP_HOOK_VERSION)
static HMODULE g_self = nullptr;                             // our module: a fail-fast's frames inside it are skipped
static const int kFrames = 16;
struct ModName { ULONG_PTR base; char name[48]; };
static ModName g_mods[24];
static volatile LONG g_nMods;

// ---- text (no CRT: the exit / crash path)
struct Out { char* p; char* e; };
static void put(Out& o, const char* s) { while (*s && o.p < o.e) *o.p++ = *s++; }
static void put_u(Out& o, unsigned long long v) { char t[24]; int n = 0; do { t[n++] = (char)('0' + v % 10); v /= 10; } while (v); while (n && o.p < o.e) *o.p++ = t[--n]; }
static void put_hex8(Out& o, unsigned v) { static const char k[] = "0123456789ABCDEF"; put(o, "0x"); for (int i = 7; i >= 0; i--) if (o.p < o.e) *o.p++ = k[(v >> (i * 4)) & 15]; }
static unsigned long long unix_now() {
    FILETIME ft; GetSystemTimeAsFileTime(&ft);
    unsigned long long t = ((unsigned long long)ft.dwHighDateTime << 32) | ft.dwLowDateTime;
    return t >= 116444736000000000ull ? (t - 116444736000000000ull) / 10000000ull : 0;
}
static void put_hex(Out& o, unsigned long long v) {   // 0x + upper-case hex, no leading zeros
    static const char k[] = "0123456789ABCDEF"; char t[16]; int n = 0;
    do { t[n++] = k[v & 15]; v >>= 4; } while (v);
    put(o, "0x"); while (n && o.p < o.e) *o.p++ = t[--n];
}
// a JSON-safe file-name character (module names go into a JSON string)
static bool name_char(unsigned c) { return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '.' || c == '_' || c == '-' || c == '+'; }

// ---- module names for the crash location
// at init (allocations are fine there): note a loaded module's file name (no path)
static void add_module(HMODULE h) {
    if (!h) return;
    for (LONG i = 0; i < g_nMods; i++) if (g_mods[i].base == (ULONG_PTR)h) return;
    if (g_nMods >= (LONG)_countof(g_mods)) return;
    wchar_t p[MAX_PATH]; DWORD n = GetModuleFileNameW(h, p, MAX_PATH);
    if (!n || n >= MAX_PATH) return;
    const wchar_t* f = wcsrchr(p, L'\\'); f = f ? f + 1 : p;
    ModName& m = g_mods[g_nMods]; int i = 0;
    for (; f[i] && i < (int)sizeof(m.name) - 1; i++) m.name[i] = name_char(f[i]) ? (char)f[i] : '_';
    m.name[i] = 0; m.base = (ULONG_PTR)h;
    InterlockedIncrement(&g_nMods);
}
// a mapped image's name from its export directory ("lua-5.1.5" -> "lua-5.1.5.dll"), else "module_<timestamp>"
static void put_image_name(Out& o, const unsigned char* base) {
    const IMAGE_DOS_HEADER* dh = (const IMAGE_DOS_HEADER*)base;
    if (dh->e_magic != IMAGE_DOS_SIGNATURE || dh->e_lfanew <= 0 || dh->e_lfanew > 0x1000) { put(o, "module"); return; }
    const IMAGE_NT_HEADERS64* nh = (const IMAGE_NT_HEADERS64*)(base + dh->e_lfanew);
    if (nh->Signature != IMAGE_NT_SIGNATURE || nh->OptionalHeader.Magic != IMAGE_NT_OPTIONAL_HDR64_MAGIC) { put(o, "module"); return; }
    const DWORD size = nh->OptionalHeader.SizeOfImage;
    const IMAGE_DATA_DIRECTORY& ed = nh->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_EXPORT];
    if (nh->OptionalHeader.NumberOfRvaAndSizes > IMAGE_DIRECTORY_ENTRY_EXPORT && ed.VirtualAddress && ed.Size >= sizeof(IMAGE_EXPORT_DIRECTORY) &&
        ed.VirtualAddress + sizeof(IMAGE_EXPORT_DIRECTORY) <= size) {
        const IMAGE_EXPORT_DIRECTORY* ex = (const IMAGE_EXPORT_DIRECTORY*)(base + ed.VirtualAddress);
        if (ex->Name && ex->Name < size) {
            const char* s = (const char*)(base + ex->Name); int n = 0; bool dot = false;
            while (n < 40 && ex->Name + n < size && s[n] && name_char((unsigned char)s[n])) { dot = dot || s[n] == '.'; n++; }
            if (n > 0 && (ex->Name + n >= size || s[n] == 0)) {
                for (int i = 0; i < n && o.p < o.e; i++) *o.p++ = s[i];
                if (!dot) put(o, ".dll");
                return;
            }
        }
    }
    put(o, "module_"); put_hex8(o, nh->FileHeader.TimeDateStamp);
}
// "<module>+0x<offset>" for a code address; "no module 0x<address>" outside every image (freed or generated code)
static void put_where(Out& o, ULONG_PTR pc) {
    PVOID base = nullptr;
    if (!RtlPcToFileHeader((PVOID)pc, &base) || !base) { put(o, "no module "); put_hex(o, pc); return; }
    const char* nm = nullptr;
    for (LONG i = 0; i < g_nMods && i < (LONG)_countof(g_mods); i++) if (g_mods[i].base == (ULONG_PTR)base) { nm = g_mods[i].name; break; }
    if (nm) put(o, nm); else put_image_name(o, (const unsigned char*)base);
    put(o, "+"); put_hex(o, pc - (ULONG_PTR)base);
}
static bool in_self(ULONG_PTR pc) { PVOID b = nullptr; return g_self && RtlPcToFileHeader((PVOID)pc, &b) && b == (PVOID)g_self; }

// ---- the crash record: frames from a context (the crash path runs once: g_final), unwound under __try
// plain data, zero-initialized at namespace scope (no guarded local static in the crash path)
struct Crash {
    bool has, hasAccess; unsigned access; ULONG_PTR addr, where;
    ULONG_PTR pcs[kFrames]; int n; DWORD tid;
};
static Crash g_crash;                                        // the one crash record (g_final: written once)
static CONTEXT g_walkCtx;                                    // static: no large frame on a nearly full stack
static int walk(const CONTEXT* from, ULONG_PTR* pcs, int max, bool skipSelf) {
    int n = 0;
    __try {
        g_walkCtx = *from;
        for (int guard = 0; n < max && guard < 64 && g_walkCtx.Rip; guard++) {
            if (!(skipSelf && n == 0 && in_self(g_walkCtx.Rip))) pcs[n++] = g_walkCtx.Rip;
            DWORD64 imageBase = 0;
            PRUNTIME_FUNCTION f = RtlLookupFunctionEntry(g_walkCtx.Rip, &imageBase, nullptr);
            if (f) { PVOID hd = nullptr; DWORD64 est = 0; RtlVirtualUnwind(UNW_FLAG_NHANDLER, imageBase, g_walkCtx.Rip, f, &g_walkCtx, &hd, &est, nullptr); }
            else { g_walkCtx.Rip = *(const DWORD64*)g_walkCtx.Rsp; g_walkCtx.Rsp += 8; }   // a leaf: the return address on top
        }
    } __except (EXCEPTION_EXECUTE_HANDLER) {}
    return n;
}
static void crash_from_exception(Crash& c, const EXCEPTION_POINTERS* ep) {
    c.has = true; c.tid = GetCurrentThreadId();
    const EXCEPTION_RECORD* er = ep ? ep->ExceptionRecord : nullptr;
    if (!er) return;
    c.where = (ULONG_PTR)er->ExceptionAddress;
    if ((er->ExceptionCode == EXCEPTION_ACCESS_VIOLATION || er->ExceptionCode == EXCEPTION_IN_PAGE_ERROR) && er->NumberParameters >= 2) {
        c.hasAccess = true; c.access = (unsigned)er->ExceptionInformation[0]; c.addr = (ULONG_PTR)er->ExceptionInformation[1];
    }
    if (er->ExceptionCode != EXCEPTION_STACK_OVERFLOW && ep->ContextRecord) c.n = walk(ep->ContextRecord, c.pcs, kFrames, false);
}
// a fail-fast through TerminateProcess: no exception context, so from here, our own frames skipped
static void crash_from_here(Crash& c) {
    c.has = true; c.tid = GetCurrentThreadId();
    static CONTEXT here; RtlCaptureContext(&here);
    c.n = walk(&here, c.pcs, kFrames, true);
    if (c.n > 0) c.where = c.pcs[0];
}
static void put_crash(Out& o, const Crash& c) {
    __try {
        if (c.where) { put(o, ",\"where\":\""); put_where(o, c.where); put(o, "\""); }
        if (c.hasAccess) {
            put(o, ",\"access\":\""); put(o, c.access == 0 ? "read" : c.access == 1 ? "write" : c.access == 8 ? "execute" : "other");
            put(o, "\",\"addr\":\""); put_hex(o, c.addr); put(o, "\"");
        }
        if (g_threadRole) { const char* r = g_threadRole(c.tid); put(o, ",\"thread\":\""); put(o, r ? r : "other"); put(o, "\""); }
        if (g_version) { put(o, ",\"hook\":\""); for (const char* s = g_version; *s && o.p < o.e; s++) *o.p++ = name_char((unsigned char)*s) ? *s : '_'; put(o, "\""); }
        if (c.n > 0) {
            put(o, ",\"stack\":[");
            for (int i = 0; i < c.n; i++) { if (i) put(o, ","); put(o, "\""); put_where(o, c.pcs[i]); put(o, "\""); }
            put(o, "]");
        }
    } __except (EXCEPTION_EXECUTE_HANDLER) {}
}
// {"pid":N,"state":"...","heartbeat":T,"phase":"menu|world","code":null|"0x..."[, crash fields]}\r\n
static ULONG format(char* buf, size_t cap, const char* state, bool hasCode, unsigned code, const Crash* crash = nullptr) {
    Out o{ buf, buf + cap - 4 };                         // room for "}\r\n" even when the crash fields fill the buffer
    put(o, "{\"pid\":"); put_u(o, g_pid);
    put(o, ",\"state\":\""); put(o, state);
    put(o, "\",\"heartbeat\":"); put_u(o, unix_now());
    put(o, ",\"phase\":\""); put(o, g_world ? "world" : "menu");
    put(o, "\",\"code\":"); if (hasCode) { put(o, "\""); put_hex8(o, code); put(o, "\""); } else put(o, "null");
    if (crash && crash->has) {
        char* mark = o.p;
        put_crash(o, *crash);
        if (o.p >= o.e) o.p = mark;                      // cut off: drop the crash fields rather than write broken JSON
    }
    o.e = buf + cap - 1;
    put(o, "}\r\n");
    *o.p = 0;
    return (ULONG)(o.p - buf);
}

// ---- files (ntdll only)
static bool build_target(Target& t, const wchar_t* dir, const wchar_t* tmpName) {
    // NT paths "\??\<dir>\<name>"; dir is a full DOS path (with a drive letter) or a UNC path (two leading
    // backslashes, then server and share)
    const wchar_t* pre = (dir[0] == L'\\' && dir[1] == L'\\') ? L"\\??\\UNC" : L"\\??\\";
    const wchar_t* d = (dir[0] == L'\\' && dir[1] == L'\\') ? dir + 1 : dir;
    if (wcslen(pre) + wcslen(d) + 40 >= _countof(t.tmp)) return false;
    swprintf_s(t.tmp, L"%s%s\\%s", pre, d, tmpName);
    t.us.Buffer = t.tmp; t.us.Length = (USHORT)(wcslen(t.tmp) * 2); t.us.MaximumLength = t.us.Length + 2;
    memset(&t.ren, 0, sizeof(t.ren));
    t.ren.ReplaceIfExists = TRUE;
    swprintf_s(t.ren.FileName, L"%s%s\\session.json", pre, d);
    t.ren.FileNameLength = (ULONG)(wcslen(t.ren.FileName) * 2);
    t.renSize = (ULONG)(offsetof(RenameInfo, FileName) + t.ren.FileNameLength);
    return true;
}
static bool write_file(Target& t, const char* buf, ULONG len) {
    HANDLE h = nullptr; Iosb io = {};
    ObjAttr oa = { sizeof(ObjAttr), nullptr, &t.us, 0x40 /* OBJ_CASE_INSENSITIVE */, nullptr, nullptr };
    LONG st = pNtCreateFile(&h, GENERIC_WRITE | DELETE | SYNCHRONIZE, &oa, &io, nullptr, FILE_ATTRIBUTE_NORMAL, FILE_SHARE_READ,
                            5 /* FILE_OVERWRITE_IF */, 0x20 | 0x40 /* FILE_SYNCHRONOUS_IO_NONALERT | FILE_NON_DIRECTORY_FILE */, nullptr, 0);
    if (st < 0) { InterlockedIncrement(&g_writeFails); return false; }
    st = pNtWriteFile(h, nullptr, nullptr, nullptr, &io, buf, len, nullptr, nullptr);
    if (st >= 0 && io.Information == len) st = pNtSetInformationFile(h, &io, &t.ren, t.renSize, 10 /* FileRenameInformation */);
    else if (st >= 0) st = -1;
    pNtClose(h);
    if (st < 0) { InterlockedIncrement(&g_writeFails); return false; }
    InterlockedIncrement(&g_writes);
    return true;
}

// ---- states
static void beat() {
    if (!g_on || g_final) return;
    while (InterlockedCompareExchange(&g_lock, 1, 0) != 0) { if (g_final) return; Sleep(1); }   // the end keeps the lock
    if (!g_final) write_file(g_beatT, g_beatBuf, format(g_beatBuf, sizeof(g_beatBuf), "running", false, 0));
    InterlockedExchange(&g_lock, 0);
}
// the end of the session; the first call wins, later ones do nothing
// ep: the exception (an unhandled exception); here: a fail-fast through TerminateProcess (unwind from the caller)
static void final_state(const char* state, bool hasCode, unsigned code, const EXCEPTION_POINTERS* ep = nullptr, bool here = false) {
    if (!g_on || InterlockedCompareExchange(&g_final, 1, 0) != 0) return;
    // let a heartbeat write in flight finish its rename first (at most ~250 ms: at ExitProcess its thread is gone)
    for (int i = 0; i < 250 && InterlockedCompareExchange(&g_lock, 1, 0) != 0; i++) Sleep(1);
    if (ep) crash_from_exception(g_crash, ep); else if (here) crash_from_here(g_crash);
    write_file(g_finalT, g_finalBuf, format(g_finalBuf, sizeof(g_finalBuf), state, hasCode, code, &g_crash));
}

static LONG WINAPI filter(EXCEPTION_POINTERS* ep) {
    if (InterlockedCompareExchange(&g_inFilter, 1, 0) != 0) return EXCEPTION_CONTINUE_SEARCH;   // re-entry (a filter chaining back)
    unsigned code = ep && ep->ExceptionRecord ? (unsigned)ep->ExceptionRecord->ExceptionCode : 0;
    final_state("crashed", true, code, ep);
    LPTOP_LEVEL_EXCEPTION_FILTER prev = g_prev;
    LONG r = prev && prev != filter ? prev(ep) : EXCEPTION_CONTINUE_SEARCH;
    InterlockedExchange(&g_inFilter, 0);
    return r;
}
// the engine's TerminateProcess import (and the test) goes through here
static BOOL WINAPI terminate_wrap(HANDLE h, UINT code) {
    if (g_on && (h == GetCurrentProcess() || GetProcessId(h) == GetCurrentProcessId()))
        final_state(code >= 0xC0000000u ? "crashed" : "exited", code >= 0xC0000000u, code, nullptr, code >= 0xC0000000u);
    return g_realTerminate(h, code);
}
// DllMain DLL_PROCESS_DETACH: processTerminating = (lpReserved != NULL), i.e. ExitProcess (not FreeLibrary)
static void on_detach(bool processTerminating) {
    if (processTerminating) final_state("exited", false, 0);
}

static DWORD WINAPI beat_thread(LPVOID) {
    ULONGLONG last = GetTickCount64();
    for (;;) {
        Sleep(g_pollMs);
        if (g_final) return 0;
        bool w = !g_world && g_isWorld && g_isWorld();
        if (w) InterlockedExchange(&g_world, 1);
        ULONGLONG now = GetTickCount64();
        if (w || now - last >= g_beatMs) { beat(); last = now; }
    }
}

// dir = <game>\stonehearth_expanded (exists). Writes "running", installs the filter, starts the heartbeat thread.
static bool start(const wchar_t* dir) {
    HMODULE nt = GetModuleHandleW(L"ntdll.dll");
    if (!nt) return false;
    pNtCreateFile = (NtCreateFile_t)GetProcAddress(nt, "NtCreateFile");
    pNtWriteFile = (NtWriteFile_t)GetProcAddress(nt, "NtWriteFile");
    pNtSetInformationFile = (NtSetInformationFile_t)GetProcAddress(nt, "NtSetInformationFile");
    pNtClose = (NtClose_t)GetProcAddress(nt, "NtClose");
    if (!pNtCreateFile || !pNtWriteFile || !pNtSetInformationFile || !pNtClose) return false;
    if (!build_target(g_beatT, dir, L"session.json.tmp") || !build_target(g_finalT, dir, L"session.json.ftmp")) return false;
    g_pid = GetCurrentProcessId();
    // module names for a crash location (more can be added by the hook with add_module; late loads use export names)
    add_module(GetModuleHandleW(nullptr)); add_module(nt); add_module(GetModuleHandleW(L"kernelbase.dll")); add_module(GetModuleHandleW(L"kernel32.dll"));
    add_module(GetModuleHandleW(L"ucrtbase.dll")); add_module(g_self);
    g_on = 1;
    beat();
    if (!g_writes) { g_on = 0; return false; }
    g_prev = SetUnhandledExceptionFilter(filter);
    HANDLE th = CreateThread(nullptr, 0, beat_thread, nullptr, 0, nullptr);
    if (th) CloseHandle(th);
    if (g_log) g_log(g_prev ? "session.json: running (heartbeat 30 s); crash filter chains to the one installed before"
                            : "session.json: running (heartbeat 30 s); crash filter installed (no earlier one)");
    return true;
}

}   // namespace sess
