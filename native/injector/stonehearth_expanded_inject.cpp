// stonehearth_expanded_inject.cpp - launch the DEV copy of Stonehearth (or attach to it) and load stonehearth_expanded.dll into it.
// Safety: refuses any process whose image is not C:\Dev\Stonehearth\x64\Stonehearth.exe, so the developer's own Steam
// install of the game can never be targeted. Nothing on disk is modified.
//
// Usage:
//   stonehearth_expanded_inject.exe --launch            start the dev copy, wait for the engine to load, inject
//   stonehearth_expanded_inject.exe --pid <pid>         inject into an already running dev-copy process
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <psapi.h>
#include <cstdio>
#include <cstring>
#include <cwchar>
#include <string>

static const wchar_t* kGameExe  = L"C:\\Dev\\Stonehearth\\x64\\Stonehearth.exe";
static const wchar_t* kGameDir  = L"C:\\Dev\\Stonehearth";

static std::wstring self_dir() {
    wchar_t p[MAX_PATH]; GetModuleFileNameW(nullptr, p, MAX_PATH);
    std::wstring s(p); return s.substr(0, s.find_last_of(L'\\'));
}

static bool image_is_dev_copy(HANDLE proc) {
    wchar_t img[MAX_PATH]; DWORD n = MAX_PATH;
    if (!QueryFullProcessImageNameW(proc, 0, img, &n)) return false;
    return _wcsicmp(img, kGameExe) == 0;
}

// features.ini "mh_early=1" (the hook's own file: SHEXP_FEATURES, else the default path): inject as soon as the engine
// dlls are mapped instead of 3 s later; the hook then installs its mod hash hooks first and waits those 3 s itself.
static bool feature_on(const char* key) {
    wchar_t path[MAX_PATH];
    DWORD n = GetEnvironmentVariableW(L"SHEXP_FEATURES", path, MAX_PATH);
    if (n == 0 || n >= MAX_PATH) wcscpy_s(path, L"C:\\Dev\\StonehearthPerf\\native\\features.ini");
    FILE* f = nullptr;
    if (_wfopen_s(&f, path, L"r") != 0 || !f) return false;
    char line[128], name[64]; int v = 0; bool on = false;
    while (fgets(line, sizeof(line), f))
        if (sscanf_s(line, " %63[a-z_] = %d", name, (unsigned)sizeof(name), &v) == 2 && strcmp(name, key) == 0) on = v != 0;
    fclose(f);
    return on;
}

static bool has_module(HANDLE proc, const wchar_t* name) {
    HMODULE mods[1024]; DWORD needed = 0;
    if (!EnumProcessModulesEx(proc, mods, sizeof(mods), &needed, LIST_MODULES_64BIT)) return false;
    for (DWORD i = 0; i < needed / sizeof(HMODULE); i++) {
        wchar_t b[MAX_PATH];
        if (GetModuleBaseNameW(proc, mods[i], b, MAX_PATH) && _wcsicmp(b, name) == 0) return true;
    }
    return false;
}

static int inject(HANDLE proc, const std::wstring& dll) {
    if (!image_is_dev_copy(proc)) { fwprintf(stderr, L"REFUSED: target is not %s\n", kGameExe); return 3; }
    if (has_module(proc, L"stonehearth_expanded.dll")) { fwprintf(stderr, L"already injected\n"); return 0; }
    size_t bytes = (dll.size() + 1) * sizeof(wchar_t);
    void* remote = VirtualAllocEx(proc, nullptr, bytes, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
    if (!remote || !WriteProcessMemory(proc, remote, dll.c_str(), bytes, nullptr)) { fwprintf(stderr, L"remote alloc/write failed (%lu)\n", GetLastError()); return 4; }
    auto loadLib = (LPTHREAD_START_ROUTINE)GetProcAddress(GetModuleHandleW(L"kernel32.dll"), "LoadLibraryW");
    HANDLE th = CreateRemoteThread(proc, nullptr, 0, loadLib, remote, 0, nullptr);
    if (!th) { fwprintf(stderr, L"CreateRemoteThread failed (%lu)\n", GetLastError()); return 5; }
    WaitForSingleObject(th, 15000);
    DWORD code = 0; GetExitCodeThread(th, &code);
    CloseHandle(th);
    VirtualFreeEx(proc, remote, 0, MEM_RELEASE);
    if (!code) { fwprintf(stderr, L"LoadLibraryW returned NULL in target\n"); return 6; }
    wprintf(L"injected %s\n", dll.c_str());
    return 0;
}

int wmain(int argc, wchar_t** argv) {
    std::wstring dll = self_dir() + L"\\stonehearth_expanded.dll";
    if (GetFileAttributesW(dll.c_str()) == INVALID_FILE_ATTRIBUTES) { fwprintf(stderr, L"missing %s\n", dll.c_str()); return 2; }

    if (argc >= 3 && wcscmp(argv[1], L"--pid") == 0) {
        DWORD pid = (DWORD)_wtoi(argv[2]);
        HANDLE proc = OpenProcess(PROCESS_ALL_ACCESS, FALSE, pid);
        if (!proc) { fwprintf(stderr, L"OpenProcess(%lu) failed (%lu)\n", pid, GetLastError()); return 2; }
        int r = inject(proc, dll); CloseHandle(proc); return r;
    }
    if (argc >= 2 && wcscmp(argv[1], L"--launch") == 0) {
        // Community start-up fix (Steam guide "Game Start Fix" by findersword): the game ships OpenSSL 1.0.2h
        // (x64\libeay32.dll), whose SHA-extension code path crashes on some newer CPUs. Masking the SHA bit of the
        // CPUID leaf-7 word (OPENSSL_ia32cap ":~0x20000000") makes OpenSSL use its plain code: same hashes, no SHA-NI.
        // The game inherits our environment; a value the player already set is kept.
        wchar_t cap[64];
        if (GetEnvironmentVariableW(L"OPENSSL_ia32cap", cap, 64) == 0) SetEnvironmentVariableW(L"OPENSSL_ia32cap", L":~0x20000000");
        STARTUPINFOW si = { sizeof(si) }; PROCESS_INFORMATION pi = {};
        std::wstring cmd = L"\"" + std::wstring(kGameExe) + L"\"";
        if (!CreateProcessW(kGameExe, &cmd[0], nullptr, nullptr, FALSE, 0, nullptr, kGameDir, &si, &pi)) {
            fwprintf(stderr, L"CreateProcess failed (%lu)\n", GetLastError()); return 2;
        }
        wprintf(L"launched pid %lu\n", pi.dwProcessId);
        // stonehearthd.dll and lua-5.1.5.dll are static imports; wait until both are mapped, then a little longer
        // (mh_early: no extra wait - the hook waits the 3 s itself after installing the mod hash hooks).
        bool early = feature_on("mh_early");
        int step = early ? 10 : 100;
        for (int i = 0; i < 60000 / step && !(has_module(pi.hProcess, L"stonehearthd.dll") && has_module(pi.hProcess, L"lua-5.1.5.dll")); i++) Sleep(step);
        if (early) wprintf(L"mh_early: injecting as soon as the engine dlls are mapped\n");
        else Sleep(3000);
        DWORD alive = 0; GetExitCodeProcess(pi.hProcess, &alive);
        if (alive != STILL_ACTIVE) { fwprintf(stderr, L"game exited before injection\n"); return 7; }
        int r = inject(pi.hProcess, dll);
        CloseHandle(pi.hThread); CloseHandle(pi.hProcess);
        return r;
    }
    fwprintf(stderr, L"usage: stonehearth_expanded_inject.exe --launch | --pid <pid>\n");
    return 1;
}
