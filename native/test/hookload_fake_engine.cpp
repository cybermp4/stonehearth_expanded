// A fake stonehearthd.dll for native\test\hookload_test.cpp (built as fake_engine\stonehearthd.dll): like the real
// engine it imports lua-5.1.5.dll statically, so the Lua DLL's DllMain runs while this image is mapped but none of
// its code has run - the moment the hash gate checks the engine. 8 MB of zeros cover both hash sites' RVAs (0x70EB50,
// 0x70F3F0): the bytes there are never the engine's. hookload_test patches a copy's TimeDateStamp / SizeOfImage to the
// 1.1.0.949 values for the "right build, other bytes" case.
#include <windows.h>

extern "C" __declspec(dllimport) void* luaL_newstate(void);
extern "C" __declspec(dllimport) void lua_close(void* L);

extern "C" __declspec(dllexport) char fake_engine_space[0x800000];
char fake_engine_space[0x800000];

extern "C" __declspec(dllexport) int fake_engine_touch(void) {
    void* L = luaL_newstate();                 // the import is used, so lua-5.1.5.dll stays a static dependency
    if (L) lua_close(L);
    return fake_engine_space[0x100];
}
