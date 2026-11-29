// luasyntax.cpp - syntax-check Lua files with the game's own lua-5.1.5.dll (luaL_loadbuffer only; nothing is executed).
// Usage: luasyntax.exe <path-to-lua-5.1.5.dll> <file.lua> [more.lua ...]
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <cstdio>
#include <vector>

struct lua_State;
typedef lua_State* (*newstate_t)();
typedef int (*loadbuffer_t)(lua_State*, const char*, size_t, const char*);
typedef const char* (*tolstring_t)(lua_State*, int, size_t*);
typedef void (*close_t)(lua_State*);

int main(int argc, char** argv) {
    if (argc < 3) { fprintf(stderr, "usage: luasyntax <lua dll> <file.lua>...\n"); return 2; }
    HMODULE lua = LoadLibraryA(argv[1]);
    if (!lua) { fprintf(stderr, "cannot load %s\n", argv[1]); return 2; }
    auto newstate = (newstate_t)GetProcAddress(lua, "luaL_newstate");
    auto loadbuffer = (loadbuffer_t)GetProcAddress(lua, "luaL_loadbuffer");
    auto tolstring = (tolstring_t)GetProcAddress(lua, "lua_tolstring");
    auto closef = (close_t)GetProcAddress(lua, "lua_close");
    if (!newstate || !loadbuffer || !tolstring || !closef) { fprintf(stderr, "missing lua exports\n"); return 2; }
    int bad = 0;
    for (int i = 2; i < argc; i++) {
        FILE* f = nullptr; fopen_s(&f, argv[i], "rb");
        if (!f) { printf("MISSING %s\n", argv[i]); bad++; continue; }
        std::vector<char> buf; char tmp[65536]; size_t n;
        while ((n = fread(tmp, 1, sizeof(tmp), f)) > 0) buf.insert(buf.end(), tmp, tmp + n);
        fclose(f);
        lua_State* L = newstate();
        int r = loadbuffer(L, buf.data(), buf.size(), argv[i]);
        if (r == 0) printf("OK      %s\n", argv[i]);
        else { printf("ERROR   %s\n        %s\n", argv[i], tolstring(L, -1, nullptr)); bad++; }
        closef(L);
    }
    return bad ? 1 : 0;
}
