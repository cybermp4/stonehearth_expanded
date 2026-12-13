// panic_report_test.cpp - the lua panic report (hook\src\lua_panic_report.h + our Lua DLL's radiant_set_panic_report,
// src\ldo.c luaD_throw). Each case is one process: a Lua error raised outside any protected call goes through the real
// panic path (report, then the panic function - here a stand-in for the engine's that prints PANIC -, then the DLL's
// exit(1)). Run by panic_report_test.ps1, which checks the printed lines and the exit code.
//   panic_report_test.exe <lua dll> <case>
//     table      error({message = 'boom', code = 7}) two Lua functions deep: report (table + .message), 3 stack levels, PANIC
//     string     error('plain text') from a named function
//     number     a C function raises the number 42 (no position added)
//     protected  errors inside pcall and lua_pcall only: no report, no panic (exit 0)
//     noreg      as table, but the report is not registered: PANIC only (the old behaviour)
//     cfunc      the error is raised by a C function called from Lua (luaL_error-like): the C level shows as [C]
#include <windows.h>
#include <cstdio>
#include <cstring>
#define LPR_LOG(...) (printf(__VA_ARGS__), printf("\n"), fflush(stdout))
#include "../../src/lua_panic_report.h"

using lpr::lua_State;
typedef int (*lua_CFunction)(lua_State*);
#define API(ret, name, args) typedef ret (*name##_t) args; static name##_t p_##name;
API(lua_State*, luaL_newstate, (void))
API(void, luaL_openlibs, (lua_State*))
API(int, luaL_loadbuffer, (lua_State*, const char*, size_t, const char*))
API(void, lua_call, (lua_State*, int, int))
API(int, lua_pcall, (lua_State*, int, int, int))
API(lua_CFunction, lua_atpanic, (lua_State*, lua_CFunction))
API(int, lua_gettop, (lua_State*))
API(int, lua_type, (lua_State*, int))
API(void, lua_pushcclosure, (lua_State*, lua_CFunction, int))
API(void, lua_setfield, (lua_State*, int, const char*))
API(void, lua_pushstring, (lua_State*, const char*))
API(int, lua_error, (lua_State*))
API(void, lua_settop, (lua_State*, int))
API(void, lua_pushnumber, (lua_State*, double))
static HMODULE g_dll;
template <class T> static bool res(T& p, const char* n) { p = (T)GetProcAddress(g_dll, n); if (!p) printf("MISSING EXPORT %s\n", n); return p != nullptr; }

static int panic_standin(lua_State* L) {       // the engine's panic function logs, then the DLL exits
    int top = p_lua_gettop(L);
    printf("PANIC (engine stand-in): top %d, type %s\n", top, top > 0 ? lpr::type_name(p_lua_type(L, top)) : "none");
    fflush(stdout);
    return 0;
}
static int c_raise(lua_State* L) {              // a C function that raises (like luaL_error / a luabind error)
    p_lua_pushstring(L, "raised in C");
    return p_lua_error(L);
}
static int c_raise_num(lua_State* L) {        // a number error object (Lua's error(42) would add a position and make it a string)
    p_lua_pushnumber(L, 42);
    return p_lua_error(L);
}
static void run(lua_State* L, const char* code, const char* name) {
    if (p_luaL_loadbuffer(L, code, strlen(code), name) != 0) { printf("LOAD FAILED\n"); exit(3); }
    p_lua_call(L, 0, 0);                          // unprotected: an error here panics
}

int main(int argc, char** argv) {
    if (argc < 3) { printf("usage: panic_report_test.exe <lua dll> <case>\n"); return 2; }
    g_dll = LoadLibraryA(argv[1]); if (!g_dll) { printf("load failed\n"); return 2; }
    if (!res(p_luaL_newstate, "luaL_newstate") || !res(p_luaL_openlibs, "luaL_openlibs") || !res(p_luaL_loadbuffer, "luaL_loadbuffer") ||
        !res(p_lua_call, "lua_call") || !res(p_lua_pcall, "lua_pcall") || !res(p_lua_atpanic, "lua_atpanic") || !res(p_lua_gettop, "lua_gettop") ||
        !res(p_lua_type, "lua_type") || !res(p_lua_pushcclosure, "lua_pushcclosure") || !res(p_lua_setfield, "lua_setfield") ||
        !res(p_lua_pushstring, "lua_pushstring") || !res(p_lua_error, "lua_error") || !res(p_lua_settop, "lua_settop") || !res(p_lua_pushnumber, "lua_pushnumber")) return 2;
    const char* c = argv[2];
    if (strcmp(c, "noreg") != 0) printf("INSTALL: %s\n", lpr::install(g_dll));
    lua_State* L = p_luaL_newstate();
    p_luaL_openlibs(L);
    p_lua_atpanic(L, panic_standin);
    fflush(stdout);
    if (!strcmp(c, "table") || !strcmp(c, "noreg"))
        run(L, "local function inner(x)\n  error({ message = 'boom', code = 7 })\nend\nlocal function outer()\n  inner(1)\nend\nouter()\n", "@mods/test/panic_table.lua");
    else if (!strcmp(c, "string"))
        run(L, "function named_fn()\n  error('plain text')\nend\nnamed_fn()\n", "@mods/test/panic_string.lua");
    else if (!strcmp(c, "number")) {
        p_lua_pushcclosure(L, c_raise_num, 0); p_lua_setfield(L, -10002 /* LUA_GLOBALSINDEX */, "c_raise_num");
        run(L, "c_raise_num()\n", "@mods/test/panic_number.lua");
    }
    else if (!strcmp(c, "cfunc")) {
        p_lua_pushcclosure(L, c_raise, 0); p_lua_setfield(L, -10002 /* LUA_GLOBALSINDEX */, "c_raise");
        run(L, "local function caller()\n  c_raise()\nend\ncaller()\n", "@mods/test/panic_cfunc.lua");
    } else if (!strcmp(c, "protected")) {
        run(L, "local ok, e = pcall(error, { message = 'caught' })\nassert(not ok and e.message == 'caught')\n", "@mods/test/protected.lua");
        const char* bad = "error('caught by lua_pcall')";
        p_luaL_loadbuffer(L, bad, strlen(bad), "@mods/test/protected2.lua");
        int st = p_lua_pcall(L, 0, 0, 0);
        p_lua_settop(L, 0);
        printf("PROTECTED OK (lua_pcall status %d)\n", st);
        return 0;
    } else { printf("unknown case %s\n", c); return 2; }
    printf("NOT REACHED: the error did not end the process\n");
    return 4;
}
