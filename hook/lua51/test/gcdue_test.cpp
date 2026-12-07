// gcdue_test.cpp - lua_gc(L, LUA_GCDUE) (lapi.c; the hook's gc_idle_pause asks it before the engine's idle GC loop).
// 1 = the collector has work (a cycle is running, or totalbytes >= GCthreshold), 0 = paused below the threshold; read
// only; an older dll answers -1. Checked on a real state with the engine's pacing (pause 125, stepmul 400):
//   a. after a full GC: paused below the threshold -> 0, and asking changes nothing (totalbytes, state)
//   b. gate closed (no collector work), the heap grows: 0 while below +25 %, 1 once past it (pause 125)
//   c. gate open, one STEP: a cycle runs -> 1 until it ends; at its end -> 0 again
//   d. the reason for the switch: one idle STEP in the pause state starts a NEW cycle at once (state leaves pause
//      although the heap is far below the threshold)
//   gcdue_test.exe <lua dll>          (a dll without LUA_GCDUE: prints UNSUPPORTED and exits 2)
#include <windows.h>
#include <cstdio>
#include <cstdint>
struct lua_State;
#define API(ret, name, args) typedef ret (*name##_t) args; static name##_t p_##name;
API(lua_State*, luaL_newstate, (void))
API(void, luaL_openlibs, (lua_State*))
API(int, luaL_loadbuffer, (lua_State*, const char*, size_t, const char*))
API(int, lua_pcall, (lua_State*, int, int, int))
API(void, lua_settop, (lua_State*, int))
API(void, lua_close, (lua_State*))
API(int, lua_gc, (lua_State*, int, int))
static HMODULE g_dll;
template <class T> static bool res(T& p, const char* n) { p = (T)GetProcAddress(g_dll, n); if (!p) printf("MISSING EXPORT %s\n", n); return p != nullptr; }
enum { GCCOLLECT = 2, GCCOUNT = 3, GCCOUNTB = 4, GCSTEP = 5, GCSETPAUSE = 6, GCSETSTEPMUL = 7, GCGATE = 8, GCDUE = 100 };
static int g_fail = 0;
static void check(bool ok, const char* what) { printf("%s %s\n", ok ? "ok  " : "FAIL", what); if (!ok) g_fail++; }
static long long bytes(lua_State* L) { return (long long)p_lua_gc(L, GCCOUNT, 0) * 1024 + p_lua_gc(L, GCCOUNTB, 0); }
static bool run(lua_State* L, const char* code) {
    if (p_luaL_loadbuffer(L, code, strlen(code), "t") != 0 || p_lua_pcall(L, 0, 0, 0) != 0) { printf("lua error\n"); p_lua_settop(L, 0); return false; }
    return true;
}
int main(int argc, char** argv) {
    if (argc < 2) { printf("usage: gcdue_test <lua dll>\n"); return 1; }
    g_dll = LoadLibraryA(argv[1]);
    if (!g_dll) { printf("cannot load %s\n", argv[1]); return 1; }
    if (!res(p_luaL_newstate, "luaL_newstate") || !res(p_luaL_openlibs, "luaL_openlibs") || !res(p_luaL_loadbuffer, "luaL_loadbuffer") ||
        !res(p_lua_pcall, "lua_pcall") || !res(p_lua_settop, "lua_settop") || !res(p_lua_close, "lua_close") || !res(p_lua_gc, "lua_gc")) return 1;
    lua_State* L = p_luaL_newstate();
    p_luaL_openlibs(L);
    p_lua_gc(L, GCSETPAUSE, 125); p_lua_gc(L, GCSETSTEPMUL, 400);   // the engine's values (ScriptHost init)
    run(L, "keep = {} for i = 1, 200000 do keep[i] = { i } end");   // a live heap of a few MB
    p_lua_gc(L, GCCOLLECT, 0);
    const int d0 = p_lua_gc(L, GCDUE, 0);
    if (d0 < 0) { printf("UNSUPPORTED: this dll answers %d to LUA_GCDUE (100)\n", d0); p_lua_close(L); return 2; }
    // a. after a full GC
    const long long b0 = bytes(L);
    check(d0 == 0, "a. after a full GC: no cycle due (0)");
    check(p_lua_gc(L, GCDUE, 0) == 0 && bytes(L) == b0, "a. asking is read only (same answer, same totalbytes)");
    // b. gate closed: allocate without collector work
    p_lua_gc(L, GCGATE, 1);
    run(L, "g1 = {} for i = 1, 20000 do g1[i] = { i } end");         // well under +25 %
    const long long b1 = bytes(L);
    const int d1 = p_lua_gc(L, GCDUE, 0);
    printf("     heap %lld -> %lld bytes (+%.1f %%), due %d\n", b0, b1, 100.0 * (b1 - b0) / b0, d1);
    check(d1 == 0 && b1 < b0 * 5 / 4, "b. below the pause threshold: 0");
    run(L, "g2 = {} for i = 1, 200000 do g2[i] = { i } end");        // well past +25 %
    const long long b2 = bytes(L);
    const int d2 = p_lua_gc(L, GCDUE, 0);
    printf("     heap -> %lld bytes (+%.1f %% over the full GC), due %d\n", b2, 100.0 * (b2 - b0) / b0, d2);
    check(d2 == 1 && b2 > b0 * 5 / 4, "b. past the pause threshold: 1");
    // c. gate open: a running cycle is due until it ends
    p_lua_gc(L, GCGATE, 0);
    int r = p_lua_gc(L, GCSTEP, 1);
    check(r == 0 && p_lua_gc(L, GCDUE, 0) == 1, "c. one small STEP started a cycle: 1 while it runs");
    int steps = 0;
    while (p_lua_gc(L, GCSTEP, 5) == 0 && steps < 100000) steps++;   // the engine's idle loop, until the cycle ends
    printf("     cycle ended after %d more steps\n", steps);
    check(p_lua_gc(L, GCDUE, 0) == 0, "c. at the end of the cycle: 0");
    // d. the engine's idle STEP in the pause state starts a new cycle at once
    const long long b3 = bytes(L);
    p_lua_gc(L, GCSTEP, 5);
    check(p_lua_gc(L, GCDUE, 0) == 1, "d. an idle STEP in the pause state started a NEW cycle (what gc_idle_pause skips)");
    printf("     heap at that STEP %lld bytes: far below the threshold, the cycle started anyway\n", b3);
    p_lua_close(L);
    printf("%s (%d failures)\n", g_fail ? "FAIL" : "PASS", g_fail);
    return g_fail ? 1 : 0;
}
