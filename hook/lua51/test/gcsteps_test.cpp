// gcsteps_test.cpp - the GC step probe (lua_gc_stepprobe -> RADIANT_LUA_GCSTEPPROBE; lgc.c luaC_step / freeobj, export
// radiant_gcsteps in lradiant_stats.c). Measurement only, so the test checks two things on a real state with the engine's
// pacing (pause 125, stepmul 400):
//   a. probe OFF: no step is recorded for the state (calls 0)
//   b. probe ON: allocation-driven steps (inside Lua code) and idle steps (lua_gc STEP, as the engine's idle loop) are both
//      recorded; sweep / propagate / atomic ticks > 0; frees counted by type (strings, tables, functions, userdata) and
//      about 1 in 16 sampled
//   c. same behaviour: the same script run with the probe off and on gives the same heap size at every checkpoint and the
//      same finalizer timing (heap size at every finalizer call; the probe only reads clocks and counts)
//   gcsteps_test.exe <lua dll>          (a dll without radiant_gcsteps: prints UNSUPPORTED and exits 2)
#include <windows.h>
#include <cstdio>
#include <cstdint>
#include <cstring>
#include <string>
struct lua_State;
#define API(ret, name, args) typedef ret (*name##_t) args; static name##_t p_##name;
API(lua_State*, luaL_newstate, (void))
API(void, luaL_openlibs, (lua_State*))
API(int, luaL_loadbuffer, (lua_State*, const char*, size_t, const char*))
API(int, lua_pcall, (lua_State*, int, int, int))
API(void, lua_settop, (lua_State*, int))
API(void, lua_close, (lua_State*))
API(int, lua_gc, (lua_State*, int, int))
API(void, lua_getfield, (lua_State*, int, const char*))
API(const char*, lua_tolstring, (lua_State*, int, size_t*))
static HMODULE g_dll;
template <class T> static bool res(T& p, const char* n) { p = (T)GetProcAddress(g_dll, n); if (!p) printf("MISSING EXPORT %s\n", n); return p != nullptr; }
enum { GCCOLLECT = 2, GCCOUNT = 3, GCCOUNTB = 4, GCSTEP = 5, GCSETPAUSE = 6, GCSETSTEPMUL = 7 };
#define LUA_GLOBALSINDEX (-10002)
struct StSlot { const void* g; unsigned long tid, closed; unsigned long long calls[2], ticks[2][5], atomicticks[2], freed[7],
                sampn, sampticks, emptyn, emptyticks; };
struct Steps { unsigned version, nstates; long long qpf; unsigned long long dropped; StSlot slot[16]; };
typedef const Steps* (*steps_t)();
static steps_t p_steps;
static int g_fail = 0;
static void check(bool ok, const char* what) { printf("%s %s\n", ok ? "ok  " : "FAIL", what); if (!ok) g_fail++; }
static long long bytes(lua_State* L) { return (long long)p_lua_gc(L, GCCOUNT, 0) * 1024 + p_lua_gc(L, GCCOUNTB, 0); }
static bool run(lua_State* L, const char* code) {
    if (p_luaL_loadbuffer(L, code, strlen(code), "t") != 0 || p_lua_pcall(L, 0, 0, 0) != 0) {
        size_t n = 0; const char* e = p_lua_tolstring(L, -1, &n); printf("lua error: %s\n", e ? e : "?"); p_lua_settop(L, 0); return false;
    }
    return true;
}
// the server slot of this test's state: the one whose key is not closed and that has the most calls (one state at a time)
static StSlot sum_open() {
    StSlot z; memset(&z, 0, sizeof(z));
    const Steps* s = p_steps();
    for (int i = 0; i < 16; i++) {
        const StSlot& a = s->slot[i];
        if (!a.g || a.closed) continue;
        for (int c = 0; c < 2; c++) { z.calls[c] += a.calls[c]; z.atomicticks[c] += a.atomicticks[c]; for (int k = 0; k < 5; k++) z.ticks[c][k] += a.ticks[c][k]; }
        for (int k = 0; k < 7; k++) z.freed[k] += a.freed[k];
        z.sampn += a.sampn; z.sampticks += a.sampticks; z.emptyn += a.emptyn; z.emptyticks += a.emptyticks;
    }
    return z;
}
// garbage of every kind, finalizers that log when they ran (heap size at each call), idle steps in between; returns the
// checkpoint trace. One shared proxy metatable (newproxy(proto)): newproxy(true) files every new metatable in a weak
// table keyed by address, whose resizes - and so the heap size - then differ from run to run even with the probe off.
static const char* kWork =
    "fin = fin or {} local n = 0\n"
    "if not proto then proto = newproxy(true) getmetatable(proto).__gc = function() fin[#fin + 1] = collectgarbage('count') end end\n"
    "local function mk(i) return newproxy(proto) end\n"
    "keep = keep or {}\n"
    "for r = 1, 40 do\n"
    "  local t = {}\n"
    "  for i = 1, 3000 do\n"
    "    n = n + 1\n"
    "    t[i] = { i, tostring(i * r) .. 'x', function() return i end }\n"
    "    if i % 7 == 0 then t[i][4] = mk(n) end\n"
    "    if i % 50 == 0 then keep[#keep + 1] = t[i] end\n"
    "  end\n"
    "  if r % 10 == 0 then for k = 1, #keep, 2 do keep[k] = false end end\n"
    "end\n";
static std::string trace_run(bool probe) {
    SetEnvironmentVariableA("RADIANT_LUA_GCSTEPPROBE", probe ? "1" : "0");
    lua_State* L = p_luaL_newstate();
    p_luaL_openlibs(L);
    p_lua_gc(L, GCSETPAUSE, 125); p_lua_gc(L, GCSETSTEPMUL, 400);
    std::string tr;
    char b[64];
    for (int round = 0; round < 12; round++) {
        run(L, kWork);
        sprintf_s(b, "%lld;", bytes(L)); tr += b;
        for (int s = 0; s < 20; s++) p_lua_gc(L, GCSTEP, 5);   // the engine's idle loop: lua_gc(STEP, 5)
        sprintf_s(b, "%lld|", bytes(L)); tr += b;
    }
    run(L, "fo = table.concat(fin, ',')");
    p_lua_getfield(L, LUA_GLOBALSINDEX, "fo");
    size_t n = 0; const char* s = p_lua_tolstring(L, -1, &n);
    tr += "fin:"; tr += s ? std::string(s, n) : "?";
    p_lua_settop(L, 0);
    if (probe) {
        StSlot z = sum_open();
        unsigned long long freed = 0; for (int k = 0; k < 7; k++) freed += z.freed[k];
        const double f = 1000.0 / (double)p_steps()->qpf;
        printf("     probe ON: alloc %llu calls (prop %.2f sweepstr %.2f sweep %.2f fin %.2f atomic %.2f ms), idle %llu calls "
               "(prop %.2f sweep %.2f atomic %.2f ms)\n", z.calls[0], z.ticks[0][1] * f, z.ticks[0][2] * f, z.ticks[0][3] * f,
               z.ticks[0][4] * f, z.atomicticks[0] * f, z.calls[1], z.ticks[1][1] * f, z.ticks[1][3] * f, z.atomicticks[1] * f);
        printf("     freed %llu: str %llu tab %llu fn %llu ud %llu th %llu proto %llu uv %llu; sampled %llu, timer pairs %llu\n", freed,
               z.freed[0], z.freed[1], z.freed[2], z.freed[3], z.freed[4], z.freed[5], z.freed[6], z.sampn, z.emptyn);
        check(z.calls[0] > 0, "b. allocation-driven steps recorded");
        check(z.calls[1] > 0, "b. idle-loop steps (lua_gc STEP) recorded");
        check(z.ticks[0][3] + z.ticks[1][3] > 0 && z.ticks[0][1] + z.ticks[1][1] > 0, "b. sweep and propagate ticks > 0");
        check(z.atomicticks[0] + z.atomicticks[1] > 0, "b. atomic() ticks counted apart");
        check(z.freed[0] > 0 && z.freed[1] > 0 && z.freed[2] > 0 && z.freed[3] > 0, "b. strings, tables, functions, userdata freed");
        check(z.sampn > 0 && z.sampn * 16 <= freed + 16 && z.sampn * 16 + 16 * 17 >= freed, "b. 1 in 16 frees sampled");
        check(z.emptyn > 0 && z.emptyn * 64 <= z.sampn + 64, "b. timer cost pairs 1 in 1024 frees");
    }
    else {
        StSlot z = sum_open();
        check(z.calls[0] == 0 && z.calls[1] == 0, "a. probe OFF: no steps recorded");
    }
    p_lua_close(L);
    return tr;
}
int main(int argc, char** argv) {
    if (argc < 2) { printf("usage: gcsteps_test <lua dll>\n"); return 1; }
    g_dll = LoadLibraryA(argv[1]);
    if (!g_dll) { printf("cannot load %s\n", argv[1]); return 1; }
    if (!res(p_luaL_newstate, "luaL_newstate") || !res(p_luaL_openlibs, "luaL_openlibs") || !res(p_luaL_loadbuffer, "luaL_loadbuffer") ||
        !res(p_lua_pcall, "lua_pcall") || !res(p_lua_settop, "lua_settop") || !res(p_lua_close, "lua_close") || !res(p_lua_gc, "lua_gc") ||
        !res(p_lua_getfield, "lua_getfield") || !res(p_lua_tolstring, "lua_tolstring")) return 1;
    p_steps = (steps_t)GetProcAddress(g_dll, "radiant_gcsteps");
    if (!p_steps) { printf("UNSUPPORTED: no radiant_gcsteps export\n"); return 2; }
    check(p_steps()->version == 1 && p_steps()->nstates == 5, "export version 1, 5 states");
    const std::string off = trace_run(false);
    const std::string on = trace_run(true);
    const std::string off2 = trace_run(false);
    printf("     trace (%zu chars): %.120s...\n", off.size(), off.c_str());
    auto diff = [](const std::string& a, const std::string& b, const char* what) {
        size_t i = 0; while (i < a.size() && i < b.size() && a[i] == b[i]) i++;
        if (i == a.size() && i == b.size()) return;
        size_t s = i > 40 ? i - 40 : 0;
        printf("     %s differ at %zu: ...%.80s | ...%.80s\n", what, i, a.c_str() + s, b.c_str() + s);
    };
    diff(off, on, "off/on");
    diff(off, off2, "off/off2");
    check(off == on, "c. probe ON = OFF: same heap at every checkpoint and at every finalizer call");
    check(off == off2, "c. (control) two OFF runs identical");
    printf("%s (%d failed)\n", g_fail ? "FAIL" : "PASS", g_fail);
    return g_fail ? 1 : 0;
}
