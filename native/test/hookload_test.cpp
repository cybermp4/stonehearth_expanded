// Offline test for the Lua DLL's hook loader (native\lua51\src\lradiant_hookload.c; docs\distribution_architecture.md
// 4.1). Builds a fake game folder in %TEMP% with the NEW native\lua51\build\lua-5.1.5.dll, a fake hook
// (hookload_fake_hook.dll as x64\stonehearth_expanded\stonehearth_expanded.dll, writes loaded.txt) and child exes, and checks every guard:
//   - x64\Stonehearth.exe / Stonehearth_Expanded.exe (static import, as in the game) -> the hook loads, once;
//   - another exe name, " --type=..." (a CEF subprocess), SHEXP_NO_HOOK=1, <game>\stonehearth_expanded\hook_off, no hook file, an exe
//     outside the DLL's folder -> no hook (and the process runs normally);
//   - SHEXP_NO_HOOK=0 / =11 -> the hook loads (only exactly "1" switches it off);
//   - a stonehearth_expanded.dll already loaded from elsewhere (a dev injector start) -> the loader does nothing;
//   - loaded at run time (LoadLibrary) instead of at start -> the hook loads;
//   - the hash gate's engine check, in the game's load order (Stonehearth.exe -> stonehearthd.dll -> lua-5.1.5.dll,
//     a fake engine, hookload_fake_engine.cpp): another build's TimeDateStamp / SizeOfImage -> not armed (reason
//     -2: the engine WAS found while the Lua DLL's DllMain ran); the 1.1.0.949 stamp and size with other bytes at the
//     hash sites -> not armed (reason -3), not one byte written there; the hook loads either way.
//   hookload_test.exe [<lua dll>]   (default ..\..\lua51\build\lua-5.1.5.dll next to native\build\test)
// Child mode: hookload_test.exe dyn <lua dll> [<preload hook>]. Exit code 0 = every check passed.
#include <windows.h>
#include <cstdio>
#include <string>

static int g_fail = 0, g_checks = 0;
#define CHECK(c, ...) do { g_checks++; if (!(c)) { g_fail++; printf("  FAIL: "); printf(__VA_ARGS__); printf("\n"); } } while (0)

static std::wstring g_root;
static bool exists(const std::wstring& p) { return GetFileAttributesW(p.c_str()) != INVALID_FILE_ATTRIBUTES; }
static std::wstring self_dir() { wchar_t p[MAX_PATH]; GetModuleFileNameW(nullptr, p, MAX_PATH); *wcsrchr(p, L'\\') = 0; return p; }
static int lines(const std::wstring& f) {
    HANDLE h = CreateFileW(f.c_str(), GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr, OPEN_EXISTING, 0, nullptr);
    if (h == INVALID_HANDLE_VALUE) return 0;
    char b[8192]; DWORD r = 0; ReadFile(h, b, sizeof(b), &r, nullptr); CloseHandle(h);
    int n = 0; for (DWORD i = 0; i < r; i++) n += b[i] == '\n'; return n;
}
static void copy(const std::wstring& a, const std::wstring& b) { if (!CopyFileW(a.c_str(), b.c_str(), FALSE)) printf("  copy failed: %ls -> %ls\n", a.c_str(), b.c_str()); }
// the fake engine as the 1.1.0.949 build by its headers: TimeDateStamp, and SizeOfImage with the last section stretched
// (zero-filled) to end exactly there, so the image stays consistent for the loader
static bool patch_engine_headers(const std::wstring& f, DWORD stamp, DWORD size) {
    HANDLE h = CreateFileW(f.c_str(), GENERIC_READ | GENERIC_WRITE, 0, nullptr, OPEN_EXISTING, 0, nullptr);
    if (h == INVALID_HANDLE_VALUE) return false;
    unsigned char b[4096]; DWORD r = 0; bool ok = false;
    if (ReadFile(h, b, sizeof(b), &r, nullptr) && r == sizeof(b)) {
        auto* dos = (IMAGE_DOS_HEADER*)b;
        auto* nt = (IMAGE_NT_HEADERS64*)(b + dos->e_lfanew);
        IMAGE_SECTION_HEADER* sec = IMAGE_FIRST_SECTION(nt);
        IMAGE_SECTION_HEADER& last = sec[nt->FileHeader.NumberOfSections - 1];
        if (dos->e_lfanew > 0 && dos->e_lfanew < 1024 && last.VirtualAddress < size && last.VirtualAddress % nt->OptionalHeader.SectionAlignment == 0) {
            nt->FileHeader.TimeDateStamp = stamp;
            last.Misc.VirtualSize = size - last.VirtualAddress;
            nt->OptionalHeader.SizeOfImage = size;
            DWORD w = 0; SetFilePointer(h, 0, nullptr, FILE_BEGIN);
            ok = WriteFile(h, b, sizeof(b), &w, nullptr) && w == sizeof(b);
        }
    }
    CloseHandle(h);
    return ok;
}

// run `exe args` with an extra environment variable (name=value or empty); returns the exit code
static DWORD run(const std::wstring& exe, const std::wstring& args, const wchar_t* envName = nullptr, const wchar_t* envValue = nullptr) {
    if (envName) SetEnvironmentVariableW(envName, envValue);
    std::wstring cmd = L"\"" + exe + L"\" " + args;
    STARTUPINFOW si = { sizeof(si) }; PROCESS_INFORMATION pi = {};
    std::wstring dir = exe.substr(0, exe.find_last_of(L'\\'));
    DWORD code = 0xFFFFFFFF;
    if (CreateProcessW(exe.c_str(), &cmd[0], nullptr, nullptr, FALSE, CREATE_NO_WINDOW, nullptr, dir.c_str(), &si, &pi)) {
        WaitForSingleObject(pi.hProcess, 20000); GetExitCodeProcess(pi.hProcess, &code); CloseHandle(pi.hThread); CloseHandle(pi.hProcess);
    }
    if (envName) SetEnvironmentVariableW(envName, nullptr);
    return code;
}

static void caseRun(const char* name, const std::wstring& exe, const std::wstring& args, bool wantLoad,
                    const wchar_t* envName = nullptr, const wchar_t* envValue = nullptr) {
    std::wstring marker = g_root + L"\\x64\\stonehearth_expanded\\loaded.txt";
    DeleteFileW(marker.c_str());
    DWORD code = run(exe, args, envName, envValue);
    int n = lines(marker);
    printf("[%s] exit %lu, hook loads %d\n", name, code, n);
    CHECK(code == (wantLoad ? 1u : 0u), "%s: child exit %lu, want %d (a stonehearth_expanded.dll in the process)", name, code, wantLoad ? 1 : 0);
    CHECK(n == (wantLoad ? 1 : 0), "%s: loaded.txt has %d line(s), want %d", name, n, wantLoad ? 1 : 0);
}

static int dyn_child(const wchar_t* lua, const wchar_t* preload) {
    if (preload && *preload && !LoadLibraryW(preload)) return 90;
    if (!LoadLibraryW(lua)) return 91;
    for (int i = 0; i < 40; i++) { Sleep(25); }
    HMODULE h = GetModuleHandleW(L"stonehearth_expanded.dll");
    if (!h) return 0;
    wchar_t p[MAX_PATH]; GetModuleFileNameW(h, p, MAX_PATH);
    return preload && *preload && _wcsicmp(p, preload) == 0 ? 2 : 1;   // 2 = only the preloaded copy
}

int wmain(int argc, wchar_t** argv) {
    if (argc >= 3 && !wcscmp(argv[1], L"dyn")) return dyn_child(argv[2], argc >= 4 ? argv[3] : nullptr);
    std::wstring here = self_dir();
    std::wstring lua = argc >= 2 ? argv[1] : here + L"\\..\\..\\lua51\\build\\lua-5.1.5.dll";
    wchar_t full[MAX_PATH]; GetFullPathNameW(lua.c_str(), MAX_PATH, full, nullptr); lua = full;
    if (!exists(lua)) { printf("missing %ls\n", lua.c_str()); return 2; }
    wchar_t tmp[MAX_PATH]; GetTempPathW(MAX_PATH, tmp);
    g_root = std::wstring(tmp) + L"hookload_test_" + std::to_wstring(GetCurrentProcessId());
    std::wstring x64 = g_root + L"\\x64", sh = x64 + L"\\stonehearth_expanded", gsh = g_root + L"\\stonehearth_expanded", other = g_root + L"\\elsewhere", pre = g_root + L"\\preload";
    for (auto& d : { g_root, x64, sh, gsh, other, pre }) CreateDirectoryW(d.c_str(), nullptr);
    std::wstring stat = here + L"\\hookload_static_child.exe", fake = here + L"\\hookload_fake_hook.dll", me = here + L"\\hookload_test.exe";
    copy(lua, x64 + L"\\lua-5.1.5.dll");
    copy(fake, sh + L"\\stonehearth_expanded.dll");
    copy(stat, x64 + L"\\Stonehearth.exe"); copy(stat, x64 + L"\\Stonehearth_Expanded.exe"); copy(stat, x64 + L"\\other.exe");
    copy(me, x64 + L"\\Stonehearth_dyn.exe"); copy(me, other + L"\\Stonehearth.exe"); copy(fake, pre + L"\\stonehearth_expanded.dll");
    printf("fake game folder %ls, Lua DLL %ls\n", g_root.c_str(), lua.c_str());

    caseRun("Stonehearth.exe", x64 + L"\\Stonehearth.exe", L"", true);
    caseRun("Stonehearth_Expanded.exe", x64 + L"\\Stonehearth_Expanded.exe", L"", true);
    caseRun("other exe name", x64 + L"\\other.exe", L"", false);
    caseRun("CEF subprocess --type=renderer", x64 + L"\\Stonehearth.exe", L"--type=renderer --lang=en-US", false);
    caseRun("--type= later on the line", x64 + L"\\Stonehearth.exe", L"--lang=en-US --type=gpu-process", false);
    caseRun("SHEXP_NO_HOOK=1", x64 + L"\\Stonehearth.exe", L"", false, L"SHEXP_NO_HOOK", L"1");
    caseRun("SHEXP_NO_HOOK=0", x64 + L"\\Stonehearth.exe", L"", true, L"SHEXP_NO_HOOK", L"0");
    caseRun("SHEXP_NO_HOOK=11", x64 + L"\\Stonehearth.exe", L"", true, L"SHEXP_NO_HOOK", L"11");
    { HANDLE h = CreateFileW((gsh + L"\\hook_off").c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, 0, nullptr); CloseHandle(h); }
    caseRun("<game>\\stonehearth_expanded\\hook_off", x64 + L"\\Stonehearth.exe", L"", false);
    DeleteFileW((gsh + L"\\hook_off").c_str());
    MoveFileW((sh + L"\\stonehearth_expanded.dll").c_str(), (sh + L"\\stonehearth_expanded.dll.off").c_str());
    caseRun("no hook file", x64 + L"\\Stonehearth.exe", L"", false);
    MoveFileW((sh + L"\\stonehearth_expanded.dll.off").c_str(), (sh + L"\\stonehearth_expanded.dll").c_str());
    caseRun("hook back", x64 + L"\\Stonehearth.exe", L"", true);

    // run-time loads (hookload_test.exe dyn <lua> [<preload>]): exit 1 = ours loaded, 2 = only the preloaded copy, 0 = none
    std::wstring marker = sh + L"\\loaded.txt", preMarker = pre + L"\\loaded.txt";
    DeleteFileW(marker.c_str());
    DWORD c = run(x64 + L"\\Stonehearth_dyn.exe", L"dyn \"" + x64 + L"\\lua-5.1.5.dll\"");
    printf("[run-time load, other exe name] exit %lu\n", c);
    CHECK(c == 0 && lines(marker) == 0, "an exe named Stonehearth_dyn.exe: no hook (exit %lu)", c);
    copy(me, x64 + L"\\Stonehearth.exe");               // the dynamic child under the game's name
    c = run(x64 + L"\\Stonehearth.exe", L"dyn \"" + x64 + L"\\lua-5.1.5.dll\"");
    printf("[run-time load, Stonehearth.exe] exit %lu, hook loads %d\n", c, lines(marker));
    CHECK(c == 1 && lines(marker) == 1, "loaded at run time: the hook loads (exit %lu)", c);
    DeleteFileW(marker.c_str()); DeleteFileW(preMarker.c_str());
    c = run(x64 + L"\\Stonehearth.exe", L"dyn \"" + x64 + L"\\lua-5.1.5.dll\" \"" + pre + L"\\stonehearth_expanded.dll\"");
    printf("[hook already loaded from elsewhere] exit %lu, ours %d, preloaded %d\n", c, lines(marker), lines(preMarker));
    CHECK(c == 2 && lines(marker) == 0 && lines(preMarker) == 1, "a hook already loaded (dev injector): the loader does nothing (exit %lu)", c);
    DeleteFileW(marker.c_str());
    c = run(other + L"\\Stonehearth.exe", L"dyn \"" + x64 + L"\\lua-5.1.5.dll\"");
    printf("[exe outside the DLL's folder] exit %lu\n", c);
    CHECK(c == 0 && lines(marker) == 0, "Stonehearth.exe outside <game>\\x64: no hook (exit %lu)", c);

    // the hash gate's engine check in the game's load order (hookload_engine_child.exe: bit 0 hook, bit 1 armed, bit 2 a
    // byte written at a hash site, bits 4-7 the reason + 8)
    std::wstring eng = x64 + L"\\stonehearthd.dll";
    copy(here + L"\\hookload_engine_child.exe", x64 + L"\\Stonehearth.exe");
    copy(here + L"\\fake_engine\\stonehearthd.dll", eng);
    DeleteFileW(marker.c_str());
    c = run(x64 + L"\\Stonehearth.exe", L"");
    printf("[engine: another build's stamp / size] exit 0x%lx\n", c);
    CHECK(c == (1u | ((8u - 2u) << 4)) && lines(marker) == 1, "another engine build: the hook loads, the gate is not armed, reason -2 (the engine was found) - exit 0x%lx, want 0x%x", c, 1u | ((8u - 2u) << 4));
    bool patched = patch_engine_headers(eng, 0x5C33BC76, 0x3B31000);
    CHECK(patched, "the fake engine's headers patched to the 1.1.0.949 stamp and size");
    DeleteFileW(marker.c_str());
    c = run(x64 + L"\\Stonehearth.exe", L"");
    printf("[engine: 1.1.0.949 stamp + size, other bytes at the hash sites] exit 0x%lx\n", c);
    CHECK(c == (1u | ((8u - 3u) << 4)) && lines(marker) == 1, "the right stamp and size but other site bytes: the hook loads, the gate is not armed, reason -3, no byte written - exit 0x%lx, want 0x%x", c, 1u | ((8u - 3u) << 4));
    DeleteFileW(eng.c_str());

    // tidy up
    for (auto& f : { x64 + L"\\lua-5.1.5.dll", sh + L"\\stonehearth_expanded.dll", sh + L"\\loaded.txt", x64 + L"\\Stonehearth.exe", x64 + L"\\Stonehearth_Expanded.exe",
                     x64 + L"\\other.exe", x64 + L"\\Stonehearth_dyn.exe", other + L"\\Stonehearth.exe", pre + L"\\stonehearth_expanded.dll", pre + L"\\loaded.txt" }) DeleteFileW(f.c_str());
    for (auto& d : { sh, x64, gsh, other, pre, g_root }) RemoveDirectoryW(d.c_str());
    printf("%s: %d checks, %d failed\n", g_fail ? "FAILED" : "PASSED", g_checks, g_fail);
    return g_fail ? 1 : 0;
}
