// Offline test for session_file (native\hook\session.h): session.json for the launcher's "the last game ended
// unexpectedly" check. Every end runs in its own child process (this exe with "child <mode> <dir>"); the parent reads
// the file the child left and the child's exit code.
//   session_test.exe            (needs session_test_dll.dll next to it for the ExitProcess case)
// Cases: running + heartbeat + phase menu -> world (in process); the game's two exits (TerminateProcess on itself with 0
// and 1) -> exited; a fail-fast self-termination (0xC0000409) -> crashed + code; an access violation with and without an
// earlier filter -> crashed + 0xC0000005, the earlier filter still runs and the crash is not swallowed (exit code); a
// filter that chains back to ours (no endless loop); ExitProcess from a DLL like the hook (DLL_PROCESS_DETACH, loader
// lock, the heartbeat thread already gone) -> exited; FreeLibrary-style detach -> no change; a kill from outside ->
// stays running; fast heartbeats racing the end -> the end wins; temp files gone. Exit code 0 = every check passed.
#include <windows.h>
#include <cstdio>
#include <cstring>
#include <string>
#include "../hook/session.h"

static int g_fail = 0, g_checks = 0;
#define CHECK(c, ...) do { g_checks++; if (!(c)) { g_fail++; printf("  FAIL: "); printf(__VA_ARGS__); printf("\n"); } } while (0)

static std::wstring g_dir;
static std::string rd(const std::wstring& p) {
    std::string s; FILE* f = nullptr; if (_wfopen_s(&f, p.c_str(), L"rb") || !f) return s;
    char b[4096]; size_t k; while ((k = fread(b, 1, sizeof(b), f)) > 0) s.append(b, k); fclose(f); return s;
}
static bool exists(const std::wstring& p) { return GetFileAttributesW(p.c_str()) != INVALID_FILE_ATTRIBUTES; }
static void wipe(const std::wstring& dir) {
    for (const wchar_t* n : { L"session.json", L"session.json.tmp", L"session.json.ftmp", L"prev_called", L"ready" }) DeleteFileW((dir + L"\\" + n).c_str());
}
struct Sess { bool ok = false; unsigned long long pid = 0, beat = 0; std::string state, phase, code; std::string raw; };
// strict: exactly {"pid":N,"state":"S","heartbeat":T,"phase":"P","code":null|"0x........"}\r\n
static Sess parse(const std::string& s) {
    Sess r; r.raw = s;
    unsigned long long pid = 0, beat = 0; char state[16] = {}, phase[16] = {}, code[16] = {};
    int n = 0;
    if (sscanf_s(s.c_str(), "{\"pid\":%llu,\"state\":\"%15[a-z]\",\"heartbeat\":%llu,\"phase\":\"%15[a-z]\",\"code\":%n",
                 &pid, state, (unsigned)sizeof(state), &beat, phase, (unsigned)sizeof(phase), &n) != 4 || n <= 0) return r;
    std::string rest = s.substr(n);
    if (rest == "null}\r\n") r.code = "null";
    else if (rest.size() == 15 && rest[0] == '"' && rest.compare(11, 4, "\"}\r\n") == 0) r.code = rest.substr(1, 10);
    else return r;
    (void)code;
    r.ok = true; r.pid = pid; r.beat = beat; r.state = state; r.phase = phase;
    return r;
}
static unsigned long long now_unix() { return sess::unix_now(); }

// ---- children
static volatile LONG g_worldFlag;
static bool is_world() { return g_worldFlag != 0; }
static LONG WINAPI prev_filter(EXCEPTION_POINTERS*) {
    HANDLE h = CreateFileW((g_dir + L"\\prev_called").c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, 0, nullptr);
    if (h != INVALID_HANDLE_VALUE) CloseHandle(h);
    return EXCEPTION_CONTINUE_SEARCH;
}
static LONG WINAPI loop_filter(EXCEPTION_POINTERS* ep) {   // an earlier filter that calls the top one again
    prev_filter(ep);
    return sess::filter(ep);
}
static void ready() { HANDLE h = CreateFileW((g_dir + L"\\ready").c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, 0, nullptr); if (h != INVALID_HANDLE_VALUE) CloseHandle(h); }
static int child(const char* mode) {
    SetErrorMode(SEM_NOGPFAULTERRORBOX | SEM_FAILCRITICALERRORS | SEM_NOOPENFILEERRORBOX);
    sess::g_beatMs = 200; sess::g_pollMs = 20;
    if (!strcmp(mode, "exitprocess") || !strcmp(mode, "exitprocess_world")) {
        HMODULE dll = LoadLibraryW(L"session_test_dll.dll");
        if (!dll) return 90;
        auto st = (int (*)(const wchar_t*, int, int, int))GetProcAddress(dll, "st_start");
        if (!st || !st(g_dir.c_str(), 30, 1, !strcmp(mode, "exitprocess_world"))) return 91;
        Sleep(120);                                       // heartbeats running in the DLL's thread
        ExitProcess(0);
    }
    if (!strcmp(mode, "crash") || !strcmp(mode, "crash_loop")) SetUnhandledExceptionFilter(!strcmp(mode, "crash") ? prev_filter : loop_filter);
    if (!strcmp(mode, "race")) { sess::g_beatMs = 1; sess::g_pollMs = 1; }
    if (!strcmp(mode, "world_exit")) sess::g_isWorld = is_world;
    if (!sess::start(g_dir.c_str())) return 92;
    if (!strcmp(mode, "exit0")) sess::terminate_wrap(GetCurrentProcess(), 0);
    if (!strcmp(mode, "exit1")) { HANDLE self = OpenProcess(PROCESS_TERMINATE | PROCESS_QUERY_LIMITED_INFORMATION, FALSE, GetCurrentProcessId()); sess::terminate_wrap(self, 1); }
    if (!strcmp(mode, "failfast")) sess::terminate_wrap(GetCurrentProcess(), 0xC0000409u);
    if (!strcmp(mode, "crash") || !strcmp(mode, "crash_noprev") || !strcmp(mode, "crash_loop")) { Sleep(50); *(volatile int*)nullptr = 1; }
    if (!strcmp(mode, "other")) {                         // TerminateProcess on another process: no session change
        STARTUPINFOW si = { sizeof(si) }; PROCESS_INFORMATION pi = {};
        wchar_t cmd[] = L"cmd.exe /c ping -n 5 127.0.0.1 >nul";
        if (CreateProcessW(nullptr, cmd, nullptr, nullptr, FALSE, CREATE_NO_WINDOW, nullptr, nullptr, &si, &pi)) {
            sess::terminate_wrap(pi.hProcess, 3); CloseHandle(pi.hThread); CloseHandle(pi.hProcess);
        }
        Sleep(50);
        TerminateProcess(GetCurrentProcess(), 4);          // not through the wrapper: like a kill
    }
    if (!strcmp(mode, "freelib_detach")) { sess::on_detach(false); Sleep(50); TerminateProcess(GetCurrentProcess(), 5); }
    if (!strcmp(mode, "kill")) { ready(); Sleep(60000); }
    if (!strcmp(mode, "race")) { Sleep(150); sess::terminate_wrap(GetCurrentProcess(), 0); }
    if (!strcmp(mode, "world_exit")) { Sleep(100); InterlockedExchange(&g_worldFlag, 1); Sleep(150); sess::terminate_wrap(GetCurrentProcess(), 1); }
    return 99;                                            // not reached
}

// ---- parent
static DWORD run_child(const char* mode, DWORD* pidOut, bool killAfterReady = false) {
    wchar_t exe[MAX_PATH]; GetModuleFileNameW(nullptr, exe, MAX_PATH);
    wchar_t cmd[2048]; swprintf_s(cmd, L"\"%s\" child %S \"%s\"", exe, mode, g_dir.c_str());
    STARTUPINFOW si = { sizeof(si) }; PROCESS_INFORMATION pi = {};
    wchar_t dir[MAX_PATH]; wcscpy_s(dir, exe); *wcsrchr(dir, L'\\') = 0;
    if (!CreateProcessW(nullptr, cmd, nullptr, nullptr, FALSE, 0, nullptr, dir, &si, &pi)) { printf("  cannot start child %s\n", mode); return 0xFFFFFFFF; }
    if (killAfterReady) {
        for (int i = 0; i < 500 && !exists(g_dir + L"\\ready"); i++) Sleep(10);
        Sleep(300);                                       // a heartbeat or two
        TerminateProcess(pi.hProcess, 1);
    }
    WaitForSingleObject(pi.hProcess, 20000);
    DWORD code = 0; GetExitCodeProcess(pi.hProcess, &code);
    *pidOut = pi.dwProcessId;
    CloseHandle(pi.hThread); CloseHandle(pi.hProcess);
    return code;
}
static void expect(const char* mode, const char* state, const char* phase, const char* sessCode, DWORD exitCode, bool killAfterReady = false) {
    wipe(g_dir);
    DWORD pid = 0; unsigned long long t0 = now_unix();
    DWORD code = run_child(mode, &pid, killAfterReady);
    Sess s = parse(rd(g_dir + L"\\session.json"));
    printf("[%s] exit 0x%08lX, session.json: %s", mode, code, s.raw.empty() ? "(none)\n" : s.raw.c_str());
    CHECK(s.ok, "%s: session.json has the exact format", mode);
    CHECK(s.pid == pid, "%s: pid %llu == child %lu", mode, s.pid, pid);
    CHECK(s.state == state, "%s: state '%s', want '%s'", mode, s.state.c_str(), state);
    CHECK(s.phase == phase, "%s: phase '%s', want '%s'", mode, s.phase.c_str(), phase);
    CHECK(s.code == sessCode, "%s: code '%s', want '%s'", mode, s.code.c_str(), sessCode);
    CHECK(s.beat >= t0 && s.beat <= now_unix() + 1, "%s: heartbeat %llu within the run", mode, s.beat);
    CHECK(code == exitCode, "%s: exit code 0x%08lX, want 0x%08lX (the end itself is not changed)", mode, code, exitCode);
    if (strcmp(state, "running") != 0) CHECK(!exists(g_dir + L"\\session.json.ftmp"), "%s: no session.json.ftmp left", mode);
}

static void test_in_process() {
    printf("[in process: running, heartbeat, menu -> world]\n");
    wipe(g_dir);
    sess::g_beatMs = 150; sess::g_pollMs = 10; sess::g_isWorld = is_world;
    unsigned long long t0 = now_unix();
    CHECK(sess::start(g_dir.c_str()), "start");
    Sess s = parse(rd(g_dir + L"\\session.json"));
    CHECK(s.ok && s.state == "running" && s.phase == "menu" && s.code == "null" && s.pid == GetCurrentProcessId(), "first write: running / menu / null (%s)", s.raw.c_str());
    CHECK(s.beat >= t0 && s.beat <= now_unix() + 1, "heartbeat is the current unix time");
    LONG w0 = sess::g_writes;
    Sleep(500);
    CHECK(sess::g_writes >= w0 + 2, "heartbeats keep coming (%ld -> %ld writes in 0.5 s at 150 ms)", w0, sess::g_writes);
    InterlockedExchange(&g_worldFlag, 1);
    Sleep(60);                                            // < one heartbeat period: the phase change is written at once
    s = parse(rd(g_dir + L"\\session.json"));
    CHECK(s.ok && s.phase == "world" && s.state == "running", "world written at once (%s)", s.raw.c_str());
    CHECK(!exists(g_dir + L"\\session.json.tmp"), "no session.json.tmp left after heartbeats");
    CHECK(sess::g_writeFails == 0, "no failed writes");
    // the filter is ours now, chaining to none
    LPTOP_LEVEL_EXCEPTION_FILTER cur = SetUnhandledExceptionFilter(nullptr);
    CHECK(cur == sess::filter, "our filter is the top-level filter");
    SetUnhandledExceptionFilter(cur);
    sess::g_on = 0;                                       // quiet the in-process session for the rest of the run
}

int main(int argc, char** argv) {
    wchar_t tmp[MAX_PATH]; GetTempPathW(MAX_PATH, tmp);
    if (argc >= 4 && !strcmp(argv[1], "child")) {
        wchar_t d[1024]; MultiByteToWideChar(CP_ACP, 0, argv[3], -1, d, 1024); g_dir = d;
        return child(argv[2]);
    }
    wchar_t d[MAX_PATH]; swprintf_s(d, L"%ssession_test_%lu", tmp, GetCurrentProcessId());
    g_dir = d; CreateDirectoryW(d, nullptr);
    test_in_process();
    expect("exit0", "exited", "menu", "null", 0);                 // radiant:exit -> TerminateProcess(self, 0)
    expect("exit1", "exited", "menu", "null", 1);                 // window closed -> TerminateProcess(self, 1), real handle
    expect("failfast", "crashed", "menu", "0xC0000409", 0xC0000409);
    expect("crash", "crashed", "menu", "0xC0000005", 0xC0000005);
    CHECK(exists(g_dir + L"\\prev_called"), "crash: the earlier filter still ran (chained)");
    expect("crash_noprev", "crashed", "menu", "0xC0000005", 0xC0000005);
    expect("crash_loop", "crashed", "menu", "0xC0000005", 0xC0000005);
    CHECK(exists(g_dir + L"\\prev_called"), "crash_loop: the earlier filter ran; its call back into ours did not loop");
    expect("exitprocess", "exited", "menu", "null", 0);           // DLL_PROCESS_DETACH, lpReserved != NULL
    expect("exitprocess_world", "exited", "world", "null", 0);
    expect("other", "running", "menu", "null", 4);                // TerminateProcess on another process: no change
    expect("freelib_detach", "running", "menu", "null", 5);       // detach without process exit: no change
    expect("kill", "running", "menu", "null", 1, true);           // killed from outside: stays running
    expect("race", "exited", "menu", "null", 0);                  // 1 ms heartbeats racing the end: the end wins
    expect("world_exit", "exited", "world", "null", 1);
    wipe(g_dir); RemoveDirectoryW(d);
    printf("%s: %d checks, %d failed\n", g_fail ? "FAILED" : "PASSED", g_checks, g_fail);
    return g_fail ? 1 : 0;
}
