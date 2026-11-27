// hookload_engine_child.exe for native\test\hookload_test.cpp: imports the fake stonehearthd.dll (which imports
// lua-5.1.5.dll), the game's load order. Waits for the Lua DLL's loader thread, then exits with
//   bit 0 = a stonehearth_expanded.dll is loaded, bit 1 = the hash gate is armed, bit 2 = a byte at a hash site is not zero
//   (something was written into the engine), bits 4-7 = the gate's reason code + 8 (radiant_hookgate_stats [7]),
//   0x100 = the Lua DLL has no radiant_hookgate_stats.
#include <windows.h>

extern "C" __declspec(dllimport) int fake_engine_touch(void);
typedef int (*stats_t)(double*, int);

int wmain() {
    fake_engine_touch();
    for (int i = 0; i < 40 && !GetModuleHandleW(L"stonehearth_expanded.dll"); i++) Sleep(25);
    Sleep(200);
    int code = GetModuleHandleW(L"stonehearth_expanded.dll") ? 1 : 0;
    HMODULE lua = GetModuleHandleW(L"lua-5.1.5.dll");
    stats_t s = lua ? (stats_t)GetProcAddress(lua, "radiant_hookgate_stats") : nullptr;
    double v[8] = {};
    if (!s || s(v, 8) < 8) return code | 0x100;
    if (v[0]) code |= 2;
    unsigned char* eng = (unsigned char*)GetModuleHandleW(L"stonehearthd.dll");
    const IMAGE_NT_HEADERS64* nt = (const IMAGE_NT_HEADERS64*)(eng + ((const IMAGE_DOS_HEADER*)eng)->e_lfanew);
    if (nt->OptionalHeader.SizeOfImage >= 0x710000)
        for (int k = 0; k < 16; k++) if (eng[0x70F3F0 + k] || eng[0x70EB50 + k]) { code |= 4; break; }
    return code | ((((int)v[7] + 8) & 0xF) << 4);
}
