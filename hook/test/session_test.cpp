// Offline test for session_file (hook\src\session.h): session.json for the launcher's "the last game ended
// unexpectedly" check. Every end runs in its own child process (this exe with "child <mode> <dir>"); the parent reads
// the file the child left and the child's exit code.
//   session_test.exe            (needs session_test_dll.dll next to it for the ExitProcess case)
// Cases: running + heartbeat + phase menu -> world (in process); the game's two exits (TerminateProcess on itself with 0
// and 1) -> exited; a fail-fast self-termination (0xC0000409) -> crashed + code; an access violation with and without an
// earlier filter -> crashed + 0xC0000005, the earlier filter still runs and the crash is not swallowed (exit code); a
// filter that chains back to ours (no endless loop); ExitProcess from a DLL like the hook (DLL_PROCESS_DETACH, loader
// lock, the heartbeat thread already gone) -> exited; FreeLibrary-style detach -> no change; a kill from outside ->
// stays running; fast heartbeats racing the end -> the end wins; temp files gone. Exit code 0 = every check passed.
// The crash location (GitHub issue 8): a crash write names "where" (module + offset inside the very function that
// faulted), what the access touched, the thread role, our version and the unwound stack down to ntdll; a fail-fast names
// its caller; a stack overflow names "where" without a stack walk; a normal end writes none of it. In process: module
// names from the table (the exe), from an export directory (the test DLL; a fake image "fakemod" -> "fakemod.dll"),
// "module_<timestamp>" without one, "no module" outside every image.
#include <windows.h>
#include <cstdio>
#include <cstring>
#include <cstdlib>
#include <string>
#include <vector>
#include "../src/session.h"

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
struct Sess { bool ok = false; unsigned long long pid = 0, beat = 0; std::string state, phase, code, crash; std::string raw; };
// strict: exactly {"pid":N,"state":"S","heartbeat":T,"phase":"P","code":null|"0x........"<crash fields>}\r\n, the crash
// fields ("" or ,"where":... / ,"thread":...) kept in .crash
static Sess parse(const std::string& s) {
    Sess r; r.raw = s;
    unsigned long long pid = 0, beat = 0; char state[16] = {}, phase[16] = {};
    int n = 0;
    if (sscanf_s(s.c_str(), "{\"pid\":%llu,\"state\":\"%15[a-z]\",\"heartbeat\":%llu,\"phase\":\"%15[a-z]\",\"code\":%n",
                 &pid, state, (unsigned)sizeof(state), &beat, phase, (unsigned)sizeof(phase), &n) != 4 || n <= 0) return r;
    std::string rest = s.substr(n), codeTok, tail;
    if (rest.compare(0, 4, "null") == 0) { codeTok = "null"; tail = rest.substr(4); }
    else if (rest.size() >= 12 && rest[0] == '"' && rest[11] == '"') { codeTok = rest.substr(1, 10); tail = rest.substr(12); }
    else return r;
    if (tail.size() < 3 || tail.compare(tail.size() - 3, 3, "}\r\n") != 0) return r;
    tail.resize(tail.size() - 3);
    if (!tail.empty() && tail.compare(0, 10, ",\"where\":\"") != 0 && tail.compare(0, 11, ",\"thread\":\"") != 0) return r;
    r.ok = true; r.pid = pid; r.beat = beat; r.state = state; r.phase = phase; r.code = codeTok; r.crash = tail;
    return r;
}
// a string field of the crash part ("" when absent)
static std::string field(const std::string& crash, const char* name) {
    std::string k = std::string("\"") + name + "\":\"";
    size_t i = crash.find(k); if (i == std::string::npos) return "";
    i += k.size(); size_t e = crash.find('"', i); return e == std::string::npos ? "" : crash.substr(i, e - i);
}
// the stack array's entries
static std::vector<std::string> stack_of(const std::string& crash) {
    std::vector<std::string> v; size_t i = crash.find("\"stack\":["); if (i == std::string::npos) return v;
    i += 9; size_t end = crash.find(']', i); if (end == std::string::npos) return v;
    while (i < end) { size_t a = crash.find('"', i); if (a == std::string::npos || a >= end) break; size_t b = crash.find('"', a + 1); v.push_back(crash.substr(a + 1, b - a - 1)); i = b + 1; }
    return v;
}
static bool starts_ci(const std::string& s, const char* p) { return _strnicmp(s.c_str(), p, strlen(p)) == 0; }
static unsigned long long off_of(const std::string& where) { size_t p = where.find("+0x"); return p == std::string::npos ? ~0ull : strtoull(where.c_str() + p + 3, nullptr, 16); }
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
// the faulting function of the crash cases (the parent checks that "where" lies inside it)
__declspec(noinline) static void crash_here() { *(volatile int*)nullptr = 1; }
static int (*volatile g_deep)(int);
__declspec(noinline) static int deep(int n) { volatile char pad[4096]; pad[0] = (char)n; pad[4095] = pad[0]; return g_deep(n + 1) + pad[4095]; }
static DWORD g_childMain;
static const char* role(DWORD tid) { return tid == g_childMain ? "server" : "other"; }
static int child(const char* mode) {
    SetErrorMode(SEM_NOGPFAULTERRORBOX | SEM_FAILCRITICALERRORS | SEM_NOOPENFILEERRORBOX);
    sess::g_beatMs = 200; sess::g_pollMs = 20;
    g_childMain = GetCurrentThreadId(); sess::g_threadRole = role; sess::g_version = "9.9.9-test";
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
    if (!strcmp(mode, "failfast_self")) { sess::g_self = GetModuleHandleW(nullptr); sess::terminate_wrap(GetCurrentProcess(), 0xC0000409u); }
    if (!strcmp(mode, "crash") || !strcmp(mode, "crash_noprev") || !strcmp(mode, "crash_loop")) { Sleep(50); crash_here(); }
    if (!strcmp(mode, "overflow")) { Sleep(50); g_deep = deep; return deep(0); }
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
static Sess expect(const char* mode, const char* state, const char* phase, const char* sessCode, DWORD exitCode, bool killAfterReady = false) {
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
    if (strcmp(state, "crashed") != 0) CHECK(s.crash.empty(), "%s: no crash fields on a non-crash end (%s)", mode, s.crash.c_str());
    return s;
}
// an access violation in crash_here(): where = inside crash_here, a write of address 0, the thread, our version, the
// stack from crash_here through the child down to ntdll
static void expect_crash_fields(const char* mode, const Sess& s) {
    const std::string where = field(s.crash, "where");
    // crash_here is a leaf (no prologue, no unwind entry): its first 16 bytes hold the store
    const unsigned long long b = (unsigned long long)((const unsigned char*)&crash_here - (const unsigned char*)GetModuleHandleW(nullptr)), e = b + 16;
    const unsigned long long off = off_of(where);
    CHECK(starts_ci(where, "session_test.exe+0x") && off >= b && off < e, "%s: where '%s' lies inside crash_here [0x%llX, 0x%llX)", mode, where.c_str(), b, e);
    CHECK(field(s.crash, "access") == "write" && field(s.crash, "addr") == "0x0", "%s: access write of 0x0 (%s / %s)", mode, field(s.crash, "access").c_str(), field(s.crash, "addr").c_str());
    CHECK(field(s.crash, "thread") == "server", "%s: thread role from g_threadRole ('%s')", mode, field(s.crash, "thread").c_str());
    CHECK(field(s.crash, "hook") == "9.9.9-test", "%s: our version ('%s')", mode, field(s.crash, "hook").c_str());
    auto st = stack_of(s.crash);
    bool nt = false; for (auto& f : st) nt = nt || starts_ci(f, "ntdll.dll+0x");
    CHECK(st.size() >= 4 && st.size() <= (size_t)sess::kFrames && st[0] == where && nt, "%s: the stack starts at where and unwinds down to ntdll (%zu frames)", mode, st.size());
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

// module names for the crash location
static std::string where_of(const void* pc) { char b[160]; sess::Out o{ b, b + sizeof(b) - 1 }; sess::put_where(o, (ULONG_PTR)pc); *o.p = 0; return b; }
static std::string img_name(const unsigned char* base) { char b[160]; sess::Out o{ b, b + sizeof(b) - 1 }; sess::put_image_name(o, base); *o.p = 0; return b; }
static void test_names() {
    printf("[in process: module names]\n");
    char want[160];
    const unsigned char* exe = (const unsigned char*)GetModuleHandleW(nullptr);
    sprintf_s(want, "session_test.exe+0x%llX", (unsigned long long)((const unsigned char*)&crash_here - exe));
    CHECK(where_of((const void*)&crash_here) == want, "this exe from the table noted at start: '%s' (want '%s')", where_of((const void*)&crash_here).c_str(), want);
    HMODULE dll = LoadLibraryW(L"session_test_dll.dll");
    const unsigned char* st = dll ? (const unsigned char*)GetProcAddress(dll, "st_start") : nullptr;
    if (st) sprintf_s(want, "session_test_dll.dll+0x%llX", (unsigned long long)(st - (const unsigned char*)dll));
    CHECK(st && where_of(st) == want, "a module loaded later: its export-directory name ('%s', want '%s')", st ? where_of(st).c_str() : "(no dll)", want);
    void* heap = malloc(64);
    CHECK(where_of(heap).compare(0, 12, "no module 0x") == 0, "an address outside every image: 'no module 0x...' ('%s')", where_of(heap).c_str());
    free(heap);
    // a fake mapped image: export name with / without ".dll", a broken one, none
    static unsigned char img[0x1000]; memset(img, 0, sizeof img);
    auto dh = (IMAGE_DOS_HEADER*)img; dh->e_magic = IMAGE_DOS_SIGNATURE; dh->e_lfanew = 0x80;
    auto nh = (IMAGE_NT_HEADERS64*)(img + 0x80); nh->Signature = IMAGE_NT_SIGNATURE; nh->FileHeader.TimeDateStamp = 0x5C33BC76;
    nh->OptionalHeader.Magic = IMAGE_NT_OPTIONAL_HDR64_MAGIC; nh->OptionalHeader.SizeOfImage = sizeof img; nh->OptionalHeader.NumberOfRvaAndSizes = 16;
    nh->OptionalHeader.DataDirectory[0].VirtualAddress = 0x200; nh->OptionalHeader.DataDirectory[0].Size = sizeof(IMAGE_EXPORT_DIRECTORY);
    ((IMAGE_EXPORT_DIRECTORY*)(img + 0x200))->Name = 0x300;
    strcpy_s((char*)img + 0x300, 32, "fakemod");
    CHECK(img_name(img) == "fakemod.dll", "an export name without a dot gets .dll ('%s')", img_name(img).c_str());
    strcpy_s((char*)img + 0x300, 32, "Fake-Mod_2.dll");
    CHECK(img_name(img) == "Fake-Mod_2.dll", "an export name with its extension stays ('%s')", img_name(img).c_str());
    strcpy_s((char*)img + 0x300, 32, "bad\"name");
    CHECK(img_name(img) == "module_0x5C33BC76", "a name that would break the JSON: module_<timestamp> ('%s')", img_name(img).c_str());
    nh->OptionalHeader.DataDirectory[0].VirtualAddress = 0;
    CHECK(img_name(img) == "module_0x5C33BC76", "no export directory: module_<timestamp> ('%s')", img_name(img).c_str());
    nh->OptionalHeader.DataDirectory[0].VirtualAddress = 0xFF0;
    CHECK(img_name(img) == "module_0x5C33BC76", "an export directory past the image end is not read ('%s')", img_name(img).c_str());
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
    test_names();
    expect("exit0", "exited", "menu", "null", 0);                // radiant:exit -> TerminateProcess(self, 0)
    expect("exit1", "exited", "menu", "null", 1);                 // window closed -> TerminateProcess(self, 1), real handle
    {
        Sess f = expect("failfast", "crashed", "menu", "0xC0000409", 0xC0000409);
        // no exception context: where = a frame of the caller chain (g_self not set here, so nothing is skipped), no access
        auto st = stack_of(f.crash);
        CHECK(starts_ci(field(f.crash, "where"), "session_test.exe+0x") && field(f.crash, "access").empty() && st.size() >= 3 && st[0] == field(f.crash, "where"),
              "failfast: where from the caller chain, a stack, no access fields (%s)", f.crash.c_str());
    }
    expect_crash_fields("crash", expect("crash", "crashed", "menu", "0xC0000005", 0xC0000005));
    CHECK(exists(g_dir + L"\\prev_called"), "crash: the earlier filter still ran (chained)");
    expect_crash_fields("crash_noprev", expect("crash_noprev", "crashed", "menu", "0xC0000005", 0xC0000005));
    expect_crash_fields("crash_loop", expect("crash_loop", "crashed", "menu", "0xC0000005", 0xC0000005));
    CHECK(exists(g_dir + L"\\prev_called"), "crash_loop: the earlier filter ran; its call back into ours did not loop");
    {
        // our own frames are skipped at the top of a fail-fast (g_self = the hook's module; here this exe): where = the
        // first frame outside, kernel32's thread start
        Sess f = expect("failfast_self", "crashed", "menu", "0xC0000409", 0xC0000409);
        auto st = stack_of(f.crash); bool anySelf = false; for (auto& x : st) anySelf = anySelf || starts_ci(x, "session_test.exe");
        CHECK(starts_ci(field(f.crash, "where"), "kernel32.dll+0x") && !anySelf && !st.empty(), "failfast_self: our module's frames skipped, where = the first caller outside (%s)", f.crash.c_str());
    }
    {
        // a stack overflow: where (deep's stack probe, __chkstk), the thread, no stack walk on the exhausted stack; the
        // crash goes on (exit code)
        Sess o = expect("overflow", "crashed", "menu", "0xC00000FD", 0xC00000FD);
        CHECK(starts_ci(field(o.crash, "where"), "session_test.exe+0x") && field(o.crash, "thread") == "server" && o.crash.find("\"stack\"") == std::string::npos,
              "overflow: where, the thread, no stack (%s)", o.crash.c_str());
    }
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
