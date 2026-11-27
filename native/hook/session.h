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
// Self-contained for the offline test (native\test\session_test.cpp); the engine import patch is outside, in the hook.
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
static char g_beatBuf[256], g_finalBuf[256];
static volatile LONG g_on, g_final, g_lock, g_inFilter, g_world;
static volatile LONG g_writes, g_writeFails;
static DWORD g_pid;
static DWORD g_beatMs = 30000, g_pollMs = 1000;     // the offline test shortens these
static bool (*g_isWorld)() = nullptr;                // the hook: the first game tick has run
static void (*g_log)(const char* msg) = nullptr;
static LPTOP_LEVEL_EXCEPTION_FILTER volatile g_prev;
static TerminateProcess_t g_realTerminate = TerminateProcess;   // the hook replaces it with the engine import's old value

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
// {"pid":N,"state":"...","heartbeat":T,"phase":"menu|world","code":null|"0x..."}\r\n
static ULONG format(char* buf, size_t cap, const char* state, bool hasCode, unsigned code) {
    Out o{ buf, buf + cap - 1 };
    put(o, "{\"pid\":"); put_u(o, g_pid);
    put(o, ",\"state\":\""); put(o, state);
    put(o, "\",\"heartbeat\":"); put_u(o, unix_now());
    put(o, ",\"phase\":\""); put(o, g_world ? "world" : "menu");
    put(o, "\",\"code\":"); if (hasCode) { put(o, "\""); put_hex8(o, code); put(o, "\""); } else put(o, "null");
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
static void final_state(const char* state, bool hasCode, unsigned code) {
    if (!g_on || InterlockedCompareExchange(&g_final, 1, 0) != 0) return;
    // let a heartbeat write in flight finish its rename first (at most ~250 ms: at ExitProcess its thread is gone)
    for (int i = 0; i < 250 && InterlockedCompareExchange(&g_lock, 1, 0) != 0; i++) Sleep(1);
    write_file(g_finalT, g_finalBuf, format(g_finalBuf, sizeof(g_finalBuf), state, hasCode, code));
}

static LONG WINAPI filter(EXCEPTION_POINTERS* ep) {
    if (InterlockedCompareExchange(&g_inFilter, 1, 0) != 0) return EXCEPTION_CONTINUE_SEARCH;   // re-entry (a filter chaining back)
    unsigned code = ep && ep->ExceptionRecord ? (unsigned)ep->ExceptionRecord->ExceptionCode : 0;
    final_state("crashed", true, code);
    LPTOP_LEVEL_EXCEPTION_FILTER prev = g_prev;
    LONG r = prev && prev != filter ? prev(ep) : EXCEPTION_CONTINUE_SEARCH;
    InterlockedExchange(&g_inFilter, 0);
    return r;
}
// the engine's TerminateProcess import (and the test) goes through here
static BOOL WINAPI terminate_wrap(HANDLE h, UINT code) {
    if (g_on && (h == GetCurrentProcess() || GetProcessId(h) == GetCurrentProcessId()))
        final_state(code >= 0xC0000000u ? "crashed" : "exited", code >= 0xC0000000u, code);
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
