// lua_cb_test.cpp - offline test of lua_noarg / pcall_reuse (native\hook\lua_cb_core.h) against a real lua-5.1.5.dll.
//   lua_cb_test.exe <lua dll>      run it for the game's original dll AND our rebuild (different CommonHeader)
// A. Proto layout: closure+0x20 -> Proto; linedefined / lastlinedefined match lua_getinfo(">S"); numparams / is_vararg
//    give the expected eligibility for every function shape (incl. upvalues, nested, C functions).
// B. lua_noarg: every eligible function returns exactly the same values called with an extra argument as without.
// C. pcall_reuse: a random battery (results, error strings, error tables, runtime errors, nested pcall, coroutines,
//    two handlers, state reload) through the engine's algorithm (new closure per call) and through lc_pcall_reuse:
//    same return code, same stack, same handler calls.
// D. timings (not pass/fail): ns per call of each variant.
// E. (with 4 more arguments: commons.lua filtered_trace.lua entities.lua stonehearth_expanded_tracefix_server.lua) the phase_diag
//    grid-trace probe (lc_grid_probe / lc_grid_after) around the stock and the grid_trace wrappers: subscriber, stack,
//    grid-location changes.
// Build: cl /nologo /std:c++17 /O2 /EHsc /I ..\hook lua_cb_test.cpp
#include <windows.h>
#include <stdio.h>
#include <string>
#include <vector>
#include <random>
#include <stdexcept>
#include "lua_cb_core.h"

struct lua_Debug51 { int event; const char* name; const char* namewhat; const char* what; const char* source;
                     int currentline; int nups; int linedefined; int lastlinedefined; char short_src[60]; int i_ci; };
#define API(ret, name, args) typedef ret (*name##_t) args; static name##_t p_##name;
API(lua_State*, luaL_newstate, (void))
API(void, luaL_openlibs, (lua_State*))
API(int, luaL_loadbuffer, (lua_State*, const char*, size_t, const char*))
API(const char*, lua_tolstring, (lua_State*, int, size_t*))
API(int, lua_getinfo, (lua_State*, const char*, lua_Debug51*))
API(void, lua_close, (lua_State*))
API(lua_State*, lua_newthread, (lua_State*))
API(void*, lua_newuserdata, (lua_State*, size_t))
API(void, lua_getfield, (lua_State*, int, const char*))
API(void, lua_pushinteger, (lua_State*, ptrdiff_t))
API(void, lua_pushnil, (lua_State*))
API(int, lua_toboolean, (lua_State*, int))
API(int, lua_error, (lua_State*))
API(void, lua_setfield, (lua_State*, int, const char*))
#define LOAD(name) p_##name = (name##_t)GetProcAddress(dll, #name); if (!p_##name) { printf("missing %s\n", #name); return 2; }

static LcApi A;
static int g_fail = 0;
#define CHECK(c, ...) do { if (!(c)) { if (g_fail++ < 20) { printf("FAIL %s:%d ", __FILE__, __LINE__); printf(__VA_ARGS__); printf("\n"); } } } while (0)

static std::string tostr(lua_State* L, int i) {
    const int t = A.type(L, i);
    if (t == 0) return "nil";
    if (t == 1) return p_lua_toboolean(L, i) ? "true" : "false";
    if (t == 3 || t == 4) { size_t n; const char* s = p_lua_tolstring(L, i, &n); return std::string(t == 4 ? "s:" : "v:") + std::string(s ? s : "", s ? n : 0); }
    return "type" + std::to_string(t);                    // tables / functions / userdata: compare by type only
}
static std::string stack_dump(lua_State* L) { std::string r; for (int i = 1; i <= A.gettop(L); i++) r += tostr(L, i) + "|"; return r; }
static int dostr(lua_State* L, const char* code) {
    if (p_luaL_loadbuffer(L, code, strlen(code), "test")) { printf("load error: %s\n", p_lua_tolstring(L, -1, nullptr)); return 1; }
    return A.pcall(L, 0, 1, 0);
}

static int g_h1, g_h2;
static int handler1(lua_State*) { g_h1++; return 1; }     // returns the error object unchanged
static int handler2(lua_State*) { g_h2++; return 1; }
static int engine_pcall(lua_State* L, lc_CFunction h, int nargs, int nres) {   // the engine's 0x10D6240
    int base = 0;
    if (h) { base = A.gettop(L) - nargs; A.pushcclosure(L, h, 0); A.insert(L, base); }
    const int r = A.pcall(L, nargs, nres, base);
    if (base) A.remove(L, base);
    return r;
}

// ---- F. error paths (review after the jb8_100 crash, 2026-11-18): the engine's algorithm (engine_pcall = 0x10D6240,
//      which has no exception handler) vs lc_pcall_reuse, each case on a fresh state.
static int g_fvariant; static LcHandlerCache* g_fcache; static LcPcallStats* g_fstats; static std::string g_flog;
static int f_rec(lua_State* L) { g_flog += "h" + std::to_string(A.type(L, -1)) + ","; return 1; }   // returns the error object
static int f_err(lua_State* L) { g_flog += "hE,"; A.pushstring(L, "handler failed"); return p_lua_error(L); }
static int f_pcall(lua_State* L, lc_CFunction h, int nargs, int nres) {
    if (g_fvariant == 0) return engine_pcall(L, h, nargs, nres);
    int r = lc_pcall_reuse(A, *g_fcache, *g_fstats, h, L, nargs, nres);
    if (r == INT_MIN) { g_flog += "FALLBACK,"; r = engine_pcall(L, h, nargs, nres); }
    return r;
}
static int f_nested(lua_State* L) {                       // nested(inner_fn, rethrow): a luabind pcall inside a protected call
    const int top = A.gettop(L);
    A.pushvalue(L, 1);
    const int r = f_pcall(L, f_rec, 0, 1);
    g_flog += "n" + std::to_string(r) + ":" + std::to_string(A.gettop(L) - top) + ",";
    if (p_lua_toboolean(L, 2)) { A.pushstring(L, "outer"); return p_lua_error(L); }
    return 1;
}
static int f_throw(lua_State*) { throw std::runtime_error("C++ exception inside the protected call"); }
static std::string f_case(lua_State* L, int caseIdx, lc_CFunction h, int nres, bool* threw) {
    g_flog.clear();
    const int base0 = A.gettop(L);
    p_lua_getfield(L, LC_REGISTRYINDEX, "f_cases"); A.rawgeti(L, -1, caseIdx); A.remove(L, -2);
    p_lua_pushinteger(L, 41);                             // one argument, as the Transform callbacks pass
    int r = -99;
    *threw = false;
    try { r = f_pcall(L, h, 1, nres); }
    catch (const std::exception& e) { *threw = true; g_flog += std::string("CPP:") + e.what() + ","; }
    std::string out = "rc=" + std::to_string(r) + " top+" + std::to_string(A.gettop(L) - base0) + " [";
    for (int i = base0 + 1; i <= A.gettop(L); i++) out += tostr(L, i) + "|";
    return out + "] " + g_flog;
}
static const char* kFCases =
    "local nested = nested\n"
    "return {\n"
    " function() error('boom') end,\n"
    " function() error(nil) end,\n"
    " function() error({ code = 1 }) end,\n"
    " function() error(false) end,\n"
    " function() local t = nil; return t.x end,\n"
    " function(a) return a, 2, 3 end,\n"
    " function() return nested(function() error('inner') end, false) end,\n"
    " function() return nested(function() error('inner') end, true) end,\n"
    " function() return nested(function() return 'ok' end, true) end,\n"
    " function() return nested(function() error(nil) end, false) end,\n"
    " function() return nested(function() error({}) end, true) end,\n"
    " function() return cthrow() end,\n"
    "}\n";
static void run_f() {
    const lc_CFunction handlers[] = { f_rec, f_err, nullptr };
    const int nress[] = { 0, 1, -1 };
    int cases = 0, cppThrown = 0;
    for (int ci = 1; ci <= 12; ci++)
        for (lc_CFunction h : handlers)
            for (int nres : nress) {
                std::string out[2]; bool threw[2]; int after[2];
                for (int v = 0; v < 2; v++) {
                    LcHandlerCache cache; LcPcallStats st;
                    g_fvariant = v; g_fcache = &cache; g_fstats = &st;
                    lua_State* S = p_luaL_newstate(); p_luaL_openlibs(S);
                    A.pushcclosure(S, f_nested, 0); p_lua_setfield(S, -10002, "nested");
                    A.pushcclosure(S, f_throw, 0); p_lua_setfield(S, -10002, "cthrow");
                    if (p_luaL_loadbuffer(S, kFCases, strlen(kFCases), "=f_cases") || A.pcall(S, 0, 1, 0)) { CHECK(false, "F chunk: %s", p_lua_tolstring(S, -1, nullptr)); return; }
                    p_lua_setfield(S, LC_REGISTRYINDEX, "f_cases");
                    p_lua_pushinteger(S, 5);              // something below the call, like the engine's own stack
                    out[v] = f_case(S, ci, h, nres, &threw[v]);
                    // the same state afterwards: a plain protected call must still work (and the reuse cache stays valid)
                    A.settop(S, 1);
                    bool t2 = false; g_flog.clear();
                    p_lua_getfield(S, LC_REGISTRYINDEX, "f_cases"); A.rawgeti(S, -1, 6); A.remove(S, -2); p_lua_pushinteger(S, 7);
                    int r2 = -99;
                    try { r2 = f_pcall(S, f_rec, 1, 1); } catch (...) { t2 = true; }
                    after[v] = t2 ? -1000 : r2 * 100 + A.gettop(S);
                    if (v == 1) CHECK(st.fallback == 0 || h == nullptr, "F case %d: reuse fell back", ci);
                    p_lua_close(S);
                }
                CHECK(out[0] == out[1] && threw[0] == threw[1] && after[0] == after[1],
                      "F case %d handler %d nres %d:\n   engine %s (after %d)\n   reuse  %s (after %d)", ci,
                      h == f_rec ? 1 : h == f_err ? 2 : 0, nres, out[0].c_str(), after[0], out[1].c_str(), after[1]);
                if (ci == 12 && h == f_rec && nres == 1) printf("F. C++ exception inside the protected call: %s / state after: %d\n", out[0].c_str(), after[0]);
                cases++; cppThrown += threw[0];
            }
    printf("F. %d error-path cases (string / nil / table / false / runtime errors, error in the handler, nested pcalls, C++ exception;"
           " handler, failing handler, none; nres 0 / 1 / multret): engine algorithm and pcall_reuse identical (%d with the C++ exception escaping)\n",
           cases, cppThrown);
}

int main(int argc, char** argv) {
    if (argc < 2) { printf("usage: lua_cb_test <lua-5.1.5.dll>\n"); return 2; }
    HMODULE dll = LoadLibraryA(argv[1]);
    if (!dll || !A.load(dll)) { printf("cannot load %s\n", argv[1]); return 2; }
    LOAD(luaL_newstate) LOAD(luaL_openlibs) LOAD(luaL_loadbuffer) LOAD(lua_tolstring) LOAD(lua_getinfo) LOAD(lua_close)
    LOAD(lua_newthread) LOAD(lua_newuserdata) LOAD(lua_getfield) LOAD(lua_pushinteger) LOAD(lua_pushnil) LOAD(lua_toboolean)
    LOAD(lua_error) LOAD(lua_setfield)
    lua_State* L = p_luaL_newstate(); p_luaL_openlibs(L);

    // ---- A. layout + eligibility
    const char* shapes =
        "return {\n"
        " {function() end, 1},\n"
        " {function(a) return a end, 0},\n"
        " {function(a, b, c) return c end, 0},\n"
        " {function(...) return select('#', ...) end, 0},\n"
        " {function(a, ...) return a end, 0},\n"
        " {(function() local u = 7; return function() return u end end)(), 1},\n"
        " {function()\n local a\n return a, debug.getlocal(1, 1)\n end, 1},\n"
        " {function() return arg end, 1},\n"
        " {function() local t = {} for i = 1, 3 do t[i] = function(x) return x end end return #t end, 1},\n"
        " {print, 0},\n"
        " {coroutine.wrap(function() end), 0},\n"
        " {string.format, 0},\n"
        "}\n";
    CHECK(dostr(L, shapes) == 0, "shapes chunk");
    const int tbl = A.gettop(L);
    int shapesN = 0, layoutChecked = 0;
    for (int i = 1;; i++) {
        A.rawgeti(L, tbl, i);
        if (A.type(L, -1) == 0) { A.settop(L, -2); break; }
        A.rawgeti(L, -1, 1); A.rawgeti(L, -2, 2);
        const int want = (int)strtol(p_lua_tolstring(L, -1, nullptr), nullptr, 10);
        A.settop(L, -2);                                  // fn on top
        const uint8_t* p = lc_proto(A, L, -1);
        if (p) {
            lua_Debug51 ar; memset(&ar, 0, sizeof(ar));
            A.pushvalue(L, -1);
            CHECK(p_lua_getinfo(L, ">S", &ar) != 0, "getinfo %d", i);
            CHECK(lc_proto_layout_ok(p, ar.linedefined, ar.lastlinedefined), "layout %d: proto %d/%d vs getinfo %d/%d", i,
                  *(const int*)(p + kLcProtoLinedefined), *(const int*)(p + kLcProtoLastline), ar.linedefined, ar.lastlinedefined);
            layoutChecked++;
        }
        CHECK(lc_noarg_eligible(A, L, -1) == want, "eligibility of shape %d: got %d want %d", i, lc_noarg_eligible(A, L, -1), want);
        A.settop(L, -3);
        shapesN++;
    }
    printf("A. %d shapes, %d Lua protos layout-checked\n", shapesN, layoutChecked);

    // ---- B. noarg equivalence for every eligible shape (and the AI-style closure)
    int bCalls = 0;
    for (int i = 1;; i++) {
        A.rawgeti(L, tbl, i);
        if (A.type(L, -1) == 0) { A.settop(L, -2); break; }
        A.rawgeti(L, -1, 1);
        if (lc_noarg_eligible(A, L, -1)) {
            const int top = A.gettop(L);
            A.pushvalue(L, -1); p_lua_newuserdata(L, 0x50);
            const int r1 = A.pcall(L, 1, 3, 0); const std::string s1 = stack_dump(L); A.settop(L, top);
            A.pushvalue(L, -1);
            const int r0 = A.pcall(L, 0, 3, 0); const std::string s0 = stack_dump(L); A.settop(L, top);
            CHECK(r1 == r0 && s1 == s0, "noarg shape %d: '%s' vs '%s'", i, s1.c_str(), s0.c_str());
            bCalls++;
        }
        A.settop(L, -3);
    }
    printf("B. %d eligible functions called with / without the argument\n", bCalls);
    A.settop(L, 0);

    // ---- C. pcall_reuse vs the engine's algorithm
    const char* bodies[] = {
        "return function(a, b) return (a or 0) + (b or 0), 'x' end",
        "return function() error('plain error') end",
        "return function() error({is_validator_error = true, message = 'v'}) end",
        "return function(t) return t.x.y end",
        "return function(n) local ok, e = pcall(error, 'inner'); return ok, e, n end",
        "return function(n) local co = coroutine.create(function(a) local b = coroutine.yield(a + 1); return b * 2 end)\n"
        "  local _, x = coroutine.resume(co, n or 1); local _, y = coroutine.resume(co, x); return x, y end",
        "return function(...) return select('#', ...), ... end",
        "return function() local t = setmetatable({}, {__index = function() error('meta') end}); return t.k end",
    };
    const int NB = sizeof(bodies) / sizeof(bodies[0]);
    std::mt19937 rng(7);
    LcHandlerCache cache; LcPcallStats st;
    int cCalls = 0;
    for (int round = 0; round < 3; round++) {             // round 1, 2: a fresh state (cache entries go stale)
        if (round) { p_lua_close(L); L = p_luaL_newstate(); p_luaL_openlibs(L); }
        std::vector<int> fnIdx;
        for (int b = 0; b < NB; b++) { CHECK(dostr(L, bodies[b]) == 0, "body %d", b); fnIdx.push_back(A.gettop(L)); }
        lua_State* co = p_lua_newthread(L);               // calls on a second thread of the same state (shared registry)
        const int base0 = A.gettop(L);
        for (int it = 0; it < 20000; it++) {
            lua_State* S = (it % 3 == 0) ? co : L;
            const int b = (int)(rng() % NB), nargs = (int)(rng() % 3), nres = (int)(rng() % 4) - 1;   // -1 = LUA_MULTRET
            lc_CFunction h = (it % 7 == 0) ? handler2 : ((it % 11 == 0) ? nullptr : handler1);
            std::string out[2]; int rc[2], hc[2];
            for (int v = 0; v < 2; v++) {
                const int top = A.gettop(S);
                if (S != L) { A.pushvalue(L, fnIdx[b]); }
                // move the function to S (same state: xmove via pushvalue on L then insert is not available) -> use the registry
                if (S != L) { const int ref = A.ref(L, LC_REGISTRYINDEX); A.rawgeti(S, LC_REGISTRYINDEX, ref); }
                else A.pushvalue(S, fnIdx[b]);
                for (int a = 0; a < nargs; a++) p_lua_pushinteger(S, it + a);
                const int h1 = g_h1, h2 = g_h2;
                int r;
                if (v == 0) r = engine_pcall(S, h, nargs, nres);
                else { r = lc_pcall_reuse(A, cache, st, h, S, nargs, nres); if (r == INT_MIN) r = engine_pcall(S, h, nargs, nres); }
                rc[v] = r; hc[v] = (g_h1 - h1) * 1000 + (g_h2 - h2);
                std::string d; for (int i = top + 1; i <= A.gettop(S); i++) d += tostr(S, i) + "|";
                out[v] = d + "@" + std::to_string(A.gettop(S) - top);
                A.settop(S, top);
            }
            CHECK(rc[0] == rc[1] && out[0] == out[1] && hc[0] == hc[1], "pcall body %d nargs %d nres %d: rc %d/%d out '%s' / '%s' handler %d/%d",
                  b, nargs, nres, rc[0], rc[1], out[0].c_str(), out[1].c_str(), hc[0], hc[1]);
            cCalls++;
        }
        CHECK(A.gettop(L) == base0, "stack drift on L");
        A.settop(L, 0);
    }
    printf("C. %d paired calls; reuse: %llu calls, %llu hits, %llu creates, %llu stale, %llu fallbacks\n", cCalls,
           (unsigned long long)st.calls, (unsigned long long)st.hits, (unsigned long long)st.creates, (unsigned long long)st.stale,
           (unsigned long long)st.fallback);

    // ---- D. timings
    LARGE_INTEGER f, t0, t1; QueryPerformanceFrequency(&f);
    CHECK(dostr(L, "return function() end") == 0, "timing fn");
    const int fn = A.gettop(L);
    const int N = 2000000;
    auto per = [&](LARGE_INTEGER a, LARGE_INTEGER b) { return (double)(b.QuadPart - a.QuadPart) * 1e9 / f.QuadPart / N; };
    QueryPerformanceCounter(&t0);
    for (int i = 0; i < N; i++) { A.pushvalue(L, fn); engine_pcall(L, handler1, 0, 1); A.settop(L, fn); }
    QueryPerformanceCounter(&t1); const double tEng = per(t0, t1);
    QueryPerformanceCounter(&t0);
    for (int i = 0; i < N; i++) { A.pushvalue(L, fn); lc_pcall_reuse(A, cache, st, handler1, L, 0, 1); A.settop(L, fn); }
    QueryPerformanceCounter(&t1); const double tReuse = per(t0, t1);
    QueryPerformanceCounter(&t0);
    for (int i = 0; i < N; i++) { A.pushvalue(L, fn); p_lua_newuserdata(L, 0x50); engine_pcall(L, handler1, 1, 1); A.settop(L, fn); }
    QueryPerformanceCounter(&t1); const double tArg = per(t0, t1);
    printf("D. ns per call: engine pcall %.0f, pcall_reuse %.0f; with a 0x50-byte userdata argument %.0f (luabind adds a C++ new + holder + finalizer on top)\n",
           tEng, tReuse, tArg);

    // ---- E. grid-trace census probe (needs the stock commons.lua, filtered_trace.lua, entities.lua and the mod file):
    //      the stock wrapper (filtered_trace.lua:7) and the stonehearth_expanded_tracefix grid_trace wrapper are fired through the
    //      engine's pcall with lc_grid_probe / lc_grid_after around it: the probe must name the subscriber callback, leave
    //      the stack as it was, and report a grid-location change exactly when the filter's rule says so.
    if (argc >= 6) {
        static const char* prelude = R"LUA(
local COMMONS, FT, ENT, MOD = ...
-- the game's sandbox (radiant/lib/check_sandbox.lua): no debug.getupvalue etc. (the C API used by the probe is unaffected)
for _, k in ipairs({ 'debug', 'getfenv', 'gethook', 'getregistry', 'getmetatable', 'getupvalue', 'setfenv', 'sethook',
                     'setlocal', 'setmetatable', 'setupvalue' }) do debug[k] = nil end
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return s end
local function span(path, first, last, prefix)
   local lines = {}
   for l in (read(path):gsub('\r', '') .. '\n'):gmatch('([^\n]*)\n') do lines[#lines + 1] = l end
   local body = {}
   for i = 1, first - 1 do body[i] = '' end
   for i = first, last do body[i] = lines[i] end
   body[1] = (prefix or '') .. body[1]
   return table.concat(body, '\n')
end
local H = {}
local function world(patched)
   _G.radiant = { log = { write_ = function() end },
      util = { get_global_config = function(k, d) if k == 'mods.stonehearth_expanded_tracefix.grid_trace' then return true end return d end },
      events = { listen = function(o, ev, a, b) H._rl = function() b(a) end end } }
   assert(loadstring(span(COMMONS, 7, 43), '@radiant/modules/commons.lua'))()
   local FTc = assert(loadstring(read(FT), '@radiant/modules/filtered_trace.lua'))()
   local entities = {}
   assert(loadstring(span(ENT, 1315, 1332, 'local FilteredTrace, entities = ...; '), '@radiant/modules/entities.lua'))(FTc, entities)
   radiant.entities = entities
   local stock = entities.trace_grid_location
   if patched then
      stonehearth_expanded_tracefix = nil; assert(loadstring(read(MOD), '@stonehearth_expanded_tracefix_server.lua'))(); H._rl()
      assert(entities.trace_grid_location ~= stock, 'grid_trace did not apply')
   end
   return entities.trace_grid_location
end
local P3MT = { __eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end }
local function grid(p) if not p then return nil end return setmetatable({ x = math.floor(p.x), y = math.floor(p.y), z = math.floor(p.z) }, P3MT) end
local function same(a, b) if a == nil or b == nil then return a == nil and b == nil end return a.x == b.x and a.y == b.y and a.z == b.z end
local W = { world(false), world(true) }
local st
function H.step(seed, step)
   if step == 0 then
      local s = seed
      st = { r = function(n) s = (s * 16807) % 2147483647; return (s % n) + 1 end, ent = { pos = { x = 0.5, y = 0, z = 0.5 } }, recs = {} }
      local mob = { get_world_grid_location = function() return grid(st.ent.pos) end,
                    trace_transform = function(m, reason)
                       local impl = {}
                       function impl.on_changed(t, fn) t.fn = fn; return t end
                       function impl.push_object_state(t) return t end
                       function impl.destroy(t) t.dead = true end
                       st.last_impl = impl
                       return impl end }
      st.ent.add_component = function() return mob end
      for k = 1, 2 do for n = 1, 3 do
         local rec = { t = W[k](st.ent, 'probe test') }
         rec.impl, rec.expect = st.last_impl, grid(st.ent.pos)
         rec.cb = function(loc) end
         if n > 1 then rec.t:on_changed(rec.cb); rec.set = true end
         st.recs[#st.recs + 1] = rec
      end end
   end
   local r = st.r
   local op = r(10)
   if op == 1 then st.ent.pos = nil
   elseif op == 2 then st.ent.pos = { x = r(20) + r(9) / 10, y = r(3), z = r(20) + r(9) / 10 }
   elseif op == 3 then local rec = st.recs[r(#st.recs)]; if rec.set then rec.t:on_changed(nil); rec.set = false else rec.t:on_changed(rec.cb); rec.set = true end
   else local p = st.ent.pos or { x = 0.5, y = 0, z = 0.5 }; st.ent.pos = { x = p.x + r(6) / 10, y = p.y, z = p.z + (r(2) - 1) * 0.3 } end
   local cur, out = grid(st.ent.pos), {}
   for i, rec in ipairs(st.recs) do
      local e = { fn = rec.impl.fn, cb = rec.set and rec.cb or false, arg = seed % 2 == 0, changed = false }
      if rec.set and not same(cur, rec.expect) then e.changed = true; rec.expect = cur end
      out[i] = e
   end
   return out
end
H.plain = function(a) return a end
return H
)LUA";
        CHECK(p_luaL_loadbuffer(L, prelude, strlen(prelude), "=grid_prelude") == 0, "E prelude load");
        for (int i = 2; i <= 5; i++) A.pushstring(L, argv[i]);
        const int pr = A.pcall(L, 4, 1, 0);
        if (pr) { CHECK(false, "E prelude: %s", p_lua_tolstring(L, -1, nullptr)); }
        else {
            const int H = A.gettop(L);
            { p_lua_getfield(L, H, "plain"); LcGridProbe gp; const int t0 = A.gettop(L);
              CHECK(!lc_grid_probe(A, L, t0, gp) && A.gettop(L) == t0, "E probe accepted a plain function"); A.settop(L, H); }
            int eCalls = 0, eChanged = 0, eSub = 0;
            for (int seed = 1; seed <= 60 && g_fail < 20; seed++) {
                for (int step = 0; step < 400; step++) {
                    p_lua_getfield(L, H, "step"); p_lua_pushinteger(L, seed); p_lua_pushinteger(L, step);
                    if (A.pcall(L, 2, 1, 0)) { CHECK(false, "E step: %s", p_lua_tolstring(L, -1, nullptr)); A.settop(L, H); break; }
                    const int lst = A.gettop(L);
                    for (int j = 1;; j++) {
                        A.rawgeti(L, lst, j);
                        if (A.type(L, -1) == 0) { A.settop(L, -2); break; }
                        const int e = A.gettop(L);
                        p_lua_getfield(L, e, "cb"); const void* wantSub = A.type(L, -1) == LC_TFUNCTION ? A.topointer(L, -1) : nullptr; A.settop(L, -2);
                        p_lua_getfield(L, e, "changed"); const int wantCh = p_lua_toboolean(L, -1); A.settop(L, -2);
                        p_lua_getfield(L, e, "arg"); const int withArg = p_lua_toboolean(L, -1); A.settop(L, -2);
                        p_lua_getfield(L, e, "fn");
                        const int fnIdx = A.gettop(L);
                        if (withArg) p_lua_newuserdata(L, 16);
                        const int before = A.gettop(L);
                        LcGridProbe gp;
                        const bool ok = lc_grid_probe(A, L, fnIdx, gp);
                        CHECK(ok && A.gettop(L) == before, "E seed %d step %d trace %d: probe %d, stack %d -> %d", seed, step, j, ok, before, A.gettop(L));
                        CHECK(gp.sub == wantSub, "E seed %d step %d trace %d: subscriber %p, want %p", seed, step, j, gp.sub, wantSub);
                        const int rc = engine_pcall(L, handler1, withArg ? 1 : 0, 0);
                        CHECK(rc == 0, "E seed %d step %d trace %d: call failed: %s", seed, step, j, rc ? p_lua_tolstring(L, -1, nullptr) : "");
                        if (rc) A.settop(L, e);
                        const int ch = ok ? lc_grid_after(A, L, gp) : -1;
                        CHECK(ch == wantCh, "E seed %d step %d trace %d: changed %d, want %d", seed, step, j, ch, wantCh);
                        CHECK(A.gettop(L) == e, "E stack after the call %d, want %d", A.gettop(L), e);
                        eCalls++; eChanged += wantCh; eSub += wantSub != nullptr;
                        A.settop(L, e - 1);
                    }
                    A.settop(L, H);
                }
            }
            printf("E. %d wrapper calls (stock filtered_trace + grid_trace) through the probe: %d with a subscriber, %d grid-location changes\n",
                   eCalls, eSub, eChanged);
            A.settop(L, H - 1);
        }
    }
    run_f();
    p_lua_close(L);
    printf("%s (%d failures)\n", g_fail ? "FAIL" : "PASS", g_fail);
    return g_fail ? 1 : 0;
}
