// fullgc_lazy_test.cpp - save_gc_lazy (lgc.c luaC_fullgc with luai_fullgc_lazy, export radiant_fullgc_lazy): the full GC
// that ends after the finalizers must free exactly what the normal full GC frees and run the same finalizers in the same
// order; once the incremental collector has finished its sweep the heap must be the same size.
// Two Lua states run the same deterministic object graph (tables, finalized userdata - some resurrect themselves -, weak
// tables, strings); the collector is stepped a varying amount first (pause / propagate / sweep / finalize at the full
// GC), more references are dropped, then the full GC runs the engine's way (gate open, COLLECT, gate closed) - normal in
// one state, lazy in the other. Compared: finalizer order, surviving ids (weak table), totalbytes after the lazy sweep
// has finished; then a second round (the lazy state still mid-sweep when the next full GC comes).
//   fullgc_lazy_test.exe <lua dll> [mutate]   (mutate: the lazy state skips its finalizers -> must FAIL)
#include <windows.h>
#include <cstdio>
#include <cstdint>
#include <string>
#include <vector>
struct lua_State;
#define API(ret, name, args) typedef ret (*name##_t) args; static name##_t p_##name;
API(lua_State*, luaL_newstate, (void))
API(void, luaL_openlibs, (lua_State*))
API(int, luaL_loadbuffer, (lua_State*, const char*, size_t, const char*))
API(int, lua_pcall, (lua_State*, int, int, int))
API(const char*, lua_tolstring, (lua_State*, int, size_t*))
API(void, lua_settop, (lua_State*, int))
API(void, lua_close, (lua_State*))
API(int, lua_gc, (lua_State*, int, int))
API(void, lua_pushinteger, (lua_State*, ptrdiff_t))
API(int, radiant_fullgc_lazy, (int))
static HMODULE g_dll;
template <class T> static bool res(T& p, const char* n) { p = (T)GetProcAddress(g_dll, n); if (!p) printf("MISSING EXPORT %s\n", n); return p != nullptr; }
enum { GCSTOP = 0, GCCOLLECT = 2, GCCOUNT = 3, GCCOUNTB = 4, GCSTEP = 5, GCGATE = 8 };

static const char* kScript = R"LUA(
local seed, nobj = ...
math.randomseed(seed)
objs, fin, resurrect = {}, {}, {}
allw = setmetatable({}, {__mode = 'k'})
wv = setmetatable({}, {__mode = 'v'})
local function mkud(id)
  local u = newproxy(true)
  getmetatable(u).__gc = function(x) fin[#fin + 1] = id; if id % 7 == 0 then resurrect[#resurrect + 1] = x end end
  return u
end
for i = 1, nobj do
  local t = { id = i, s = 'str' .. (i % 500), pad = { i, i * 2, tostring(i) } }
  if i % 3 == 0 then t.ud = mkud(i) end
  if i > 1 and math.random() < 0.5 then t.child = objs[math.random(#objs)] end
  objs[i] = t
  allw[t] = i
  if i % 5 == 0 then wv[i] = t end
end
function drop(p) for i = 1, #objs do if objs[i] and math.random() < p then objs[i] = false end end end
function more(n) for i = 1, n do local k = math.random(#objs); if objs[k] then objs[k].extra = { k, 'x' .. k, mkud(100000 + i) } end end end
drop(0.3)
)LUA";
static const char* kReport = R"LUA(
local ids = {}
for t, i in pairs(allw) do ids[#ids + 1] = i end
table.sort(ids)
local w = {}
for k, v in pairs(wv) do w[#w + 1] = k end
table.sort(w)
local s = {}
for i = 1, #fin do s[#s + 1] = fin[i] end
return 'fin ' .. #fin .. ' [' .. table.concat(s, ',') .. '] live ' .. #ids .. ' [' .. table.concat(ids, ',') .. '] wv ' .. #w .. ' [' .. table.concat(w, ',') .. '] res ' .. #resurrect
)LUA";

static std::string run(lua_State* L, const char* code, int nargs) {
    if (p_luaL_loadbuffer(L, code, strlen(code), "t")) { std::string e = p_lua_tolstring(L, -1, nullptr); p_lua_settop(L, 0); return "LOADERR " + e; }
    if (nargs) { /* function below the args */ }
    return "";
}
static std::string call(lua_State* L, const char* code, int a1 = -1, int a2 = -1) {
    if (p_luaL_loadbuffer(L, code, strlen(code), "t")) { std::string e = p_lua_tolstring(L, -1, nullptr); p_lua_settop(L, 0); return "LOADERR " + e; }
    int n = 0;
    if (a1 >= 0) { p_lua_pushinteger(L, a1); n++; }
    if (a2 >= 0) { p_lua_pushinteger(L, a2); n++; }
    if (p_lua_pcall(L, n, 1, 0)) { std::string e = p_lua_tolstring(L, -1, nullptr); p_lua_settop(L, 0); return "ERR " + e; }
    const char* s = p_lua_tolstring(L, -1, nullptr); std::string r = s ? s : ""; p_lua_settop(L, 0); return r;
}
static int gcstate(lua_State* L) { uint64_t G = *(uint64_t*)((uint8_t*)L + 0x20); return *(uint8_t*)(G + 0x2A); }
// heap bytes without the two buffers checkSizes() resizes at the end of a sweep (string table: global_State+0xC int size,
// 8 B per slot; concat / lexer buffer: Mbuffer at +0x60, buffsize at +0x70): the lazy sweep ends later, after more code
// ran, so those two may legitimately differ (GC timing).
static int64_t bytes(lua_State* L) {
    uint64_t G = *(uint64_t*)((uint8_t*)L + 0x20);
    const int64_t total = (int64_t)p_lua_gc(L, GCCOUNT, 0) * 1024 + p_lua_gc(L, GCCOUNTB, 0);
    return total - (int64_t)*(int32_t*)(G + 0xC) * 8 - (int64_t)*(uint64_t*)(G + 0x70);
}
static void engine_fullgc(lua_State* L, bool lazy) {        // ScriptHost 0xC5DB90: open the gate, collect, close it
    p_lua_gc(L, GCGATE, 0);
    int o = lazy ? p_radiant_fullgc_lazy(1) : 0;
    p_lua_gc(L, GCCOLLECT, 0);
    if (lazy) p_radiant_fullgc_lazy(o);
    p_lua_gc(L, GCGATE, 1);
}
static int finish_cycle(lua_State* L) {                     // the engine's idle GC: gate open, steps, gate closed
    int steps = 0;
    p_lua_gc(L, GCGATE, 0);
    while (steps < 10000000) { steps++; if (p_lua_gc(L, GCSTEP, 1) == 1) break; }
    p_lua_gc(L, GCGATE, 1);
    return steps;
}

int main(int argc, char** argv) {
    if (argc < 2) { printf("usage: fullgc_lazy_test <lua dll> [mutate]\n"); return 2; }
    const bool mutate = argc > 2 && !strcmp(argv[2], "mutate");
    g_dll = LoadLibraryA(argv[1]); if (!g_dll) { printf("load failed\n"); return 2; }
    bool ok = true;
    ok &= res(p_luaL_newstate, "luaL_newstate"); ok &= res(p_luaL_openlibs, "luaL_openlibs"); ok &= res(p_luaL_loadbuffer, "luaL_loadbuffer");
    ok &= res(p_lua_pcall, "lua_pcall"); ok &= res(p_lua_tolstring, "lua_tolstring"); ok &= res(p_lua_settop, "lua_settop");
    ok &= res(p_lua_close, "lua_close"); ok &= res(p_lua_gc, "lua_gc"); ok &= res(p_lua_pushinteger, "lua_pushinteger");
    ok &= res(p_radiant_fullgc_lazy, "radiant_fullgc_lazy");
    if (!ok) return 2;
    int cases = 0, fails = 0; int stateSeen[5] = {};
    for (int seed = 1; seed <= 12; seed++) {
        for (int pre = 0; pre < 8; pre++) {
            const int preSteps[8] = { 0, 1, 5, 30, 200, 2000, 20000, 60000 };
            lua_State* S[2]; std::string r1[2], r2[2]; int64_t b1[2], b2[2]; int st[2];
            for (int v = 0; v < 2; v++) {                   // v = 0 normal, 1 lazy
                lua_State* L = S[v] = p_luaL_newstate(); p_luaL_openlibs(L);
                p_lua_gc(L, GCGATE, 1);                     // the engine keeps the gate closed between its own steps
                std::string e = call(L, kScript, seed, 3000 + seed * 100);
                if (!e.empty()) { printf("script: %s\n", e.c_str()); return 2; }
                p_lua_gc(L, GCGATE, 0);
                for (int k = 0; k < preSteps[pre]; k++) p_lua_gc(L, GCSTEP, 0);
                p_lua_gc(L, GCGATE, 1);
                st[v] = gcstate(L);
                call(L, "drop(0.25) more(200)");
                const bool lazy = v == 1;
                if (lazy && mutate) {                       // broken variant: lazy collection without running the finalizers
                    p_lua_gc(L, GCGATE, 0); p_radiant_fullgc_lazy(1); p_lua_gc(L, GCCOLLECT, 0); p_radiant_fullgc_lazy(0); p_lua_gc(L, GCGATE, 1);
                    call(L, "fin = {}");
                } else engine_fullgc(L, lazy);
                r1[v] = call(L, kReport);
                if (lazy) finish_cycle(L);                  // the incremental collector finishes the deferred sweep
                b1[v] = bytes(L);
                // round 2: more garbage, the next full GC (the lazy state: run it again right after another lazy one)
                call(L, "drop(0.3) more(300)");
                if (lazy) { engine_fullgc(L, true); }       // straight into a full GC from the lazy end state
                else engine_fullgc(L, false);
                r2[v] = call(L, kReport);
                if (lazy) finish_cycle(L);
                b2[v] = bytes(L);
            }
            cases++; if (st[0] >= 0 && st[0] < 5) stateSeen[st[0]]++;
            bool same = r1[0] == r1[1] && r2[0] == r2[1] && b1[0] == b1[1] && b2[0] == b2[1] && st[0] == st[1];
            if (!same) {
                fails++;
                if (fails <= 3) printf("DIFF seed %d pre %d state %d/%d\n  normal r1 %.160s\n  lazy   r1 %.160s\n  bytes %lld/%lld %lld/%lld\n", seed, preSteps[pre], st[0], st[1],
                                       r1[0].c_str(), r1[1].c_str(), (long long)b1[0], (long long)b1[1], (long long)b2[0], (long long)b2[1]);
            }
            p_lua_close(S[0]); p_lua_close(S[1]);
        }
    }
    printf("%d cases, %d differences; collector state at the full GC: pause %d, propagate %d, sweepstring %d, sweep %d, finalize %d\n",
           cases, fails, stateSeen[0], stateSeen[1], stateSeen[2], stateSeen[3], stateSeen[4]);
    printf(fails ? "FAIL\n" : "PASS\n");
    return fails ? 1 : 0;
}
