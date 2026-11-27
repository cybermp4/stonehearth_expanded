// hookload_fake_hook.dll for native\test\hookload_test.cpp: stands in for stonehearth_expanded.dll. When loaded it appends
// "<pid> <exe>" to loaded.txt in its own folder, so the test sees which copy (if any) the Lua DLL loaded.
#include <windows.h>
#include <cwchar>

BOOL APIENTRY DllMain(HMODULE h, DWORD reason, LPVOID) {
    if (reason == DLL_PROCESS_ATTACH) {
        wchar_t dir[MAX_PATH], exe[MAX_PATH], f[MAX_PATH];
        GetModuleFileNameW(h, dir, MAX_PATH); *wcsrchr(dir, L'\\') = 0;
        GetModuleFileNameW(nullptr, exe, MAX_PATH);
        swprintf_s(f, L"%s\\loaded.txt", dir);
        HANDLE fh = CreateFileW(f, FILE_APPEND_DATA, FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, OPEN_ALWAYS, 0, nullptr);
        if (fh != INVALID_HANDLE_VALUE) {
            char line[600]; int n = sprintf_s(line, "%lu %ls\r\n", GetCurrentProcessId(), exe);
            DWORD w; if (n > 0) WriteFile(fh, line, (DWORD)n, &w, nullptr);
            CloseHandle(fh);
        }
    }
    return TRUE;
}
