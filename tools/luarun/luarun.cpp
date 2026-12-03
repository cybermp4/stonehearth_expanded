// luarun.cpp - run a Lua 5.1 script with a given lua-5.1.5.dll (the game's or our build): standard libs, `arg` table,
// errors with a traceback. For offline tests of Lua patches (tools\luarun\tests\*.lua). Nothing of the game is loaded.
// Usage: luarun.exe <path-to-lua-5.1.5.dll> <script.lua> [args...]
// Build: tools\luarun\build.cmd
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <cstdio>

struct lua_State;
typedef int (*lua_CFunction)(lua_State*);
typedef lua_State* (*newstate_t)();
typedef void (*openlibs_t)(lua_State*);
typedef int (*loadfile_t)(lua_State*, const char*);
typedef int (*pcall_t)(lua_State*, int, int, int);
typedef const char* (*tolstring_t)(lua_State*, int, size_t*);
typedef void (*close_t)(lua_State*);
typedef void (*createtable_t)(lua_State*, int, int);
typedef void (*pushstring_t)(lua_State*, const char*);
typedef void (*rawseti_t)(lua_State*, int, int);
typedef void (*setfield_t)(lua_State*, int, const char*);
typedef void (*getfield_t)(lua_State*, int, const char*);
typedef void (*insert_t)(lua_State*, int);
typedef int (*gettop_t)(lua_State*);

static const int LUA_GLOBALSINDEX_ = -10002;

int main(int argc, char** argv) {
    if (argc < 3) { fprintf(stderr, "usage: luarun <lua dll> <script.lua> [args...]\n"); return 2; }
    HMODULE lua = LoadLibraryA(argv[1]);
    if (!lua) { fprintf(stderr, "cannot load %s\n", argv[1]); return 2; }
#define GET(t, n) auto n = (t)GetProcAddress(lua, #n); if (!n) { fprintf(stderr, "missing export %s\n", #n); return 2; }
    GET(newstate_t, luaL_newstate) GET(openlibs_t, luaL_openlibs) GET(loadfile_t, luaL_loadfile) GET(pcall_t, lua_pcall)
    GET(tolstring_t, lua_tolstring) GET(close_t, lua_close) GET(createtable_t, lua_createtable) GET(pushstring_t, lua_pushstring)
    GET(rawseti_t, lua_rawseti) GET(setfield_t, lua_setfield) GET(getfield_t, lua_getfield) GET(insert_t, lua_insert)
    GET(gettop_t, lua_gettop)
#undef GET
    lua_State* L = luaL_newstate();
    luaL_openlibs(L);
    lua_createtable(L, argc, 0);
    for (int i = 2; i < argc; i++) { lua_pushstring(L, argv[i]); lua_rawseti(L, -2, i - 2); }
    lua_setfield(L, LUA_GLOBALSINDEX_, "arg");
    // traceback handler: debug.traceback
    lua_getfield(L, LUA_GLOBALSINDEX_, "debug");
    lua_getfield(L, -1, "traceback");
    int handler = lua_gettop(L);
    if (luaL_loadfile(L, argv[2]) != 0) { fprintf(stderr, "LOAD ERROR %s\n", lua_tolstring(L, -1, nullptr)); lua_close(L); return 1; }
    int r = lua_pcall(L, 0, 0, handler);
    if (r != 0) { fprintf(stderr, "RUN ERROR %s\n", lua_tolstring(L, -1, nullptr)); lua_close(L); return 1; }
    lua_close(L);
    return 0;
}
