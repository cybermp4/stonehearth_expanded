// hookload_static_child.exe for native\test\hookload_test.cpp: imports lua-5.1.5.dll statically, like the game (the
// engine imports it, so it loads during process start). Waits for the Lua DLL's loader thread, then exits with
// 1 = a stonehearth_expanded.dll is loaded, 0 = none.
#include <windows.h>

extern "C" __declspec(dllimport) void* luaL_newstate(void);
extern "C" __declspec(dllimport) void lua_close(void* L);

int wmain() {
    void* L = luaL_newstate();                 // the import is used, so the DLL stays a static dependency
    if (L) lua_close(L);
    for (int i = 0; i < 40 && !GetModuleHandleW(L"stonehearth_expanded.dll"); i++) Sleep(25);
    Sleep(200);                                // a late load would still show
    return GetModuleHandleW(L"stonehearth_expanded.dll") ? 1 : 0;
}
