// fastref_test.cpp - fast_ref (lapi.c luaA_ref / luaA_unref behind luaL_ref / luaL_unref, export radiant_fastref) must
// give the same refs and leave the same tables as the original luaL_ref / luaL_unref.
// Two Lua states run the same deterministic random sequence: refs of every value type (nil -> LUA_REFNIL) into the
// registry and into a plain table (absolute, relative and pseudo indices), unrefs of live refs (LIFO like luabind, and
// random), unrefs of negative refs (no-op), a t[0] that is a numeric string, collector steps in between (the registry
// is black part of the time: barriers), garbage. State A runs with radiant_fastref(0), state B with radiant_fastref(1).
// Compared after every operation: the returned ref; at checkpoints: both tables in lua_next order (key, value type, value
// / tag) - that order is the node layout -, the collector state, totalbytes, the finalizer log, a weak table of the
// referenced objects. Then a timing loop (luabind-like LIFO ref / unref with a 2 M-slot registry) per mode.
//   fastref_test.exe <lua dll> [mutate]   (mutate: B's fast_ref result is off by one for every 1000th ref -> must FAIL)
#include <windows.h>
#include <cstdio>
#include <cstdint>
#include <cstring>
#include <string>
#include <vector>
struct lua_State;
typedef double lua_Number;
#define API(ret, name, args) typedef ret (*name##_t) args; static name##_t p_##name;
API(lua_State*, luaL_newstate, (void))
API(void, luaL_openlibs, (lua_State*))
API(int, luaL_loadbuffer, (lua_State*, const char*, size_t, const char*))
API(int, lua_pcall, (lua_State*, int, int, int))
API(const char*, lua_tolstring, (lua_State*, int, size_t*))
API(void, lua_settop, (lua_State*, int))
API(int, lua_gettop, (lua_State*))
API(void, lua_close, (lua_State*))
API(int, lua_gc, (lua_State*, int, int))
API(void, lua_pushinteger, (lua_State*, ptrdiff_t))
API(void, lua_pushnumber, (lua_State*, lua_Number))
API(void, lua_pushstring, (lua_State*, const char*))
API(void, lua_pushnil, (lua_State*))
API(void, lua_pushboolean, (lua_State*, int))
API(void, lua_pushvalue, (lua_State*, int))
API(void, lua_createtable, (lua_State*, int, int))
API(void*, lua_newuserdata, (lua_State*, size_t))
API(int, lua_next, (lua_State*, int))
API(int, lua_type, (lua_State*, int))
API(lua_Number, lua_tonumber, (lua_State*, int))
API(int, lua_toboolean, (lua_State*, int))
API(void, lua_rawgeti, (lua_State*, int, int))
API(void, lua_rawseti, (lua_State*, int, int))
API(void, lua_getfield, (lua_State*, int, const char*))
API(void, lua_setfield, (lua_State*, int, const char*))
API(int, lua_setmetatable, (lua_State*, int))
API(void, lua_remove, (lua_State*, int))
API(int, luaL_ref, (lua_State*, int))
API(void, luaL_unref, (lua_State*, int, int))
API(int, radiant_fastref, (int))
static HMODULE g_dll;
template <class T> static bool res(T& p, const char* n) { p = (T)GetProcAddress(g_dll, n); if (!p) printf("MISSING EXPORT %s\n", n); return p != nullptr; }
enum { GCCOLLECT = 2, GCCOUNT = 3, GCCOUNTB = 4, GCSTEP = 5 };
enum { TNIL = 0, TBOOLEAN = 1, TLIGHTUD = 2, TNUMBER = 3, TSTRING = 4, TTABLE = 5, TFUNCTION = 6, TUSERDATA = 7, TTHREAD = 8 };
static const int REGISTRY = -10000, GLOBALS = -10002;

struct Rng { uint64_t s; uint32_t next() { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return (uint32_t)(s >> 11); } int below(int n) { return (int)(next() % (uint32_t)n); } };

static std::string run(lua_State* L, const char* code) {
    if (p_luaL_loadbuffer(L, code, strlen(code), "t")) { std::string e = p_lua_tolstring(L, -1, nullptr); p_lua_settop(L, 0); return "LOADERR " + e; }
    if (p_lua_pcall(L, 0, 1, 0)) { std::string e = p_lua_tolstring(L, -1, nullptr); p_lua_settop(L, 0); return "ERR " + e; }
    const char* s = p_lua_tolstring(L, -1, nullptr); std::string r = s ? s : ""; p_lua_settop(L, 0); return r;
}
static int gcstate(lua_State* L) { uint64_t G = *(uint64_t*)((uint8_t*)L + 0x20); return *(uint8_t*)(G + 0x2A); }

// One value of every kind; tables / userdata get a tag (t.tag / a 4-byte payload) and go into the weak table W.
static int g_tag;
static void push_value(lua_State* L, Rng& r) {
    switch (r.below(9)) {
    case 0: p_lua_pushnil(L); break;
    case 1: p_lua_pushboolean(L, r.below(2)); break;
    case 2: p_lua_pushnumber(L, r.below(100000) * 0.5); break;
    case 3: { char b[32]; sprintf_s(b, "s%d", r.below(5000)); p_lua_pushstring(L, b); break; }
    case 4: case 5: {                                       // table with a tag, tracked in the weak table W
        p_lua_createtable(L, 0, 2); p_lua_pushinteger(L, ++g_tag); p_lua_setfield(L, -2, "tag");
        p_lua_getfield(L, GLOBALS, "track"); p_lua_pushvalue(L, -2); p_lua_pcall(L, 1, 0, 0);
        break; }
    case 6: {                                               // userdata with __gc (logs its tag)
        int* u = (int*)p_lua_newuserdata(L, sizeof(int)); *u = ++g_tag;
        p_lua_getfield(L, GLOBALS, "UDMT"); p_lua_setmetatable(L, -2);
        p_lua_getfield(L, GLOBALS, "track"); p_lua_pushvalue(L, -2); p_lua_pcall(L, 1, 0, 0);
        break; }
    case 7: p_lua_getfield(L, GLOBALS, "print"); break;    // a function
    default: { char b[48]; sprintf_s(b, "long string value %d %d", r.below(100), ++g_tag); p_lua_pushstring(L, b); break; }
    }
}
static const char* kSetup = R"LUA(
-- number -> object, weak values: shows which tracked objects are still alive. Integer keys on purpose: a table keyed by
-- objects has an address-dependent layout (collisions -> rehash at different moments -> different GC step timing), which
-- makes even two states with the same code differ in their floating garbage.
W = setmetatable({}, {__mode = 'v'})
FIN = {}
UDMT = { __gc = function(u) FIN[#FIN + 1] = 'u' end }
local n = 0
function track(o) n = n + 1; W[n] = o end
T = {}                                   -- the plain table refs also go into
garbage = function(k) local g = {} for i = 1, k do g[i] = { i, tostring(i) } end end
return 'ok'
)LUA";

// table at index idx in lua_next order: "k=v;" with objects by tag
static void dump_table(lua_State* L, int idx, std::string& out) {
    p_lua_pushnil(L);
    while (p_lua_next(L, idx)) {
        char b[96];
        int kt = p_lua_type(L, -2), vt = p_lua_type(L, -1);
        if (kt == TNUMBER) sprintf_s(b, "%.17g", p_lua_tonumber(L, -2)); else if (kt == TSTRING) sprintf_s(b, "%.40s", p_lua_tolstring(L, -2, nullptr)); else sprintf_s(b, "<%d>", kt);
        out += b; out += '=';
        if (vt == TNUMBER) sprintf_s(b, "%.17g", p_lua_tonumber(L, -1));
        else if (vt == TSTRING) sprintf_s(b, "'%.40s'", p_lua_tolstring(L, -1, nullptr));
        else if (vt == TBOOLEAN) sprintf_s(b, "%d", p_lua_toboolean(L, -1));
        else if (vt == TTABLE) { p_lua_getfield(L, -1, "tag"); sprintf_s(b, "T%g", p_lua_type(L, -1) == TNUMBER ? p_lua_tonumber(L, -1) : -1.0); p_lua_settop(L, -2); }
        else if (vt == TUSERDATA) { sprintf_s(b, "U"); }
        else sprintf_s(b, "<%d>", vt);
        out += b; out += ';';
        p_lua_settop(L, -2);
    }
}
static std::string snapshot(lua_State* L) {
    std::string s;
    char b[96]; sprintf_s(b, "gc %d bytes %d.%d |", gcstate(L), p_lua_gc(L, GCCOUNT, 0), p_lua_gc(L, GCCOUNTB, 0)); s += b;
    p_lua_getfield(L, GLOBALS, "T"); int t = p_lua_gettop(L); dump_table(L, t, s); p_lua_settop(L, t - 1); s += "|";
    // registry: only numeric keys (refs + free list); string keys are the same libraries in both states
    std::string reg; dump_table(L, REGISTRY, reg);
    for (size_t a = 0; a < reg.size();) { size_t e = reg.find(';', a); if (e == std::string::npos) break; std::string item = reg.substr(a, e - a + 1); if (!item.empty() && (isdigit((unsigned char)item[0]) || item[0] == '-')) s += item; a = e + 1; }
    s += "|"; s += run(L, "local t = {} for n, o in pairs(W) do t[#t + 1] = n end table.sort(t) return #FIN .. ':' .. table.concat(t, ',')");
    return s;
}

int main(int argc, char** argv) {
    if (argc < 2) { printf("usage: fastref_test <lua dll> [mutate]\n"); return 2; }
    const bool mutate = argc > 2 && !strcmp(argv[2], "mutate");
    const bool control = argc > 2 && !strcmp(argv[2], "control");   // both states with the original code: must PASS
    g_dll = LoadLibraryA(argv[1]); if (!g_dll) { printf("load failed\n"); return 2; }
    bool ok = true;
    ok &= res(p_luaL_newstate, "luaL_newstate"); ok &= res(p_luaL_openlibs, "luaL_openlibs"); ok &= res(p_luaL_loadbuffer, "luaL_loadbuffer");
    ok &= res(p_lua_pcall, "lua_pcall"); ok &= res(p_lua_tolstring, "lua_tolstring"); ok &= res(p_lua_settop, "lua_settop");
    ok &= res(p_lua_gettop, "lua_gettop"); ok &= res(p_lua_close, "lua_close"); ok &= res(p_lua_gc, "lua_gc");
    ok &= res(p_lua_pushinteger, "lua_pushinteger"); ok &= res(p_lua_pushnumber, "lua_pushnumber"); ok &= res(p_lua_pushstring, "lua_pushstring");
    ok &= res(p_lua_pushnil, "lua_pushnil"); ok &= res(p_lua_pushboolean, "lua_pushboolean"); ok &= res(p_lua_pushvalue, "lua_pushvalue");
    ok &= res(p_lua_createtable, "lua_createtable"); ok &= res(p_lua_newuserdata, "lua_newuserdata"); ok &= res(p_lua_next, "lua_next");
    ok &= res(p_lua_type, "lua_type"); ok &= res(p_lua_tonumber, "lua_tonumber"); ok &= res(p_lua_toboolean, "lua_toboolean");
    ok &= res(p_lua_rawgeti, "lua_rawgeti"); ok &= res(p_lua_rawseti, "lua_rawseti"); ok &= res(p_lua_getfield, "lua_getfield");
    ok &= res(p_lua_setfield, "lua_setfield"); ok &= res(p_lua_setmetatable, "lua_setmetatable"); ok &= res(p_lua_remove, "lua_remove");
    ok &= res(p_luaL_ref, "luaL_ref"); ok &= res(p_luaL_unref, "luaL_unref"); ok &= res(p_radiant_fastref, "radiant_fastref");
    if (!ok) return 2;

    int cases = 0, fails = 0; long long ops = 0, refsMade = 0, unrefs = 0, nilRefs = 0, checkpoints = 0;
    for (int seed = 1; seed <= 16; seed++) {
        lua_State* S[2]; Rng rr[2]; std::vector<int> live[2][2];     // [state][0 = registry, 1 = T]
        for (int v = 0; v < 2; v++) {
            S[v] = p_luaL_newstate(); p_luaL_openlibs(S[v]);
            std::string e = run(S[v], kSetup); if (e != "ok") { printf("setup: %s\n", e.c_str()); return 2; }
            rr[v].s = 0x9E3779B97F4A7C15ull * (uint64_t)seed;
        }
        bool caseFail = false; int firstDiff = -1;
        const int nOps = 20000 + seed * 2000;
        for (int k = 0; k < nOps && !caseFail; k++) {
            int got[2] = { 0, 0 };
            const int tagBefore = g_tag;                                       // both states get the same tag stream
            for (int v = 0; v < 2; v++) {
                lua_State* L = S[v]; Rng& r = rr[v];
                g_tag = tagBefore;
                p_radiant_fastref(control ? 0 : v);
                const int op = r.below(100);
                const int which = r.below(4) == 0 ? 1 : 0;                    // 1/4 into the plain table T
                if (op < 55) {                                                  // ref
                    if (which == 0) { push_value(L, r); got[v] = p_luaL_ref(L, REGISTRY); }
                    else {
                        p_lua_getfield(L, GLOBALS, "T"); int tIdx = p_lua_gettop(L);
                        const int form = r.below(3);                           // absolute / -2 / -3 (a value between)
                        if (form == 2) p_lua_pushboolean(L, 1);
                        push_value(L, r);
                        if (form == 0) got[v] = p_luaL_ref(L, tIdx);
                        else if (form == 1) got[v] = p_luaL_ref(L, -2);
                        else got[v] = p_luaL_ref(L, -3);
                        p_lua_settop(L, tIdx - 1);
                    }
                    if (mutate && v == 1 && got[v] > 0 && (k % 1000) == 999) got[v]++;
                    if (got[v] > 0) live[v][which].push_back(got[v]);
                } else if (op < 92) {                                           // unref: LIFO mostly, random sometimes
                    auto& lv = live[v][which];
                    if (!lv.empty()) {
                        size_t i = r.below(3) == 0 ? (size_t)r.below((int)lv.size()) : lv.size() - 1;
                        int ref = lv[i]; lv.erase(lv.begin() + i);
                        if (which == 0) p_luaL_unref(L, REGISTRY, ref);
                        else { p_lua_getfield(L, GLOBALS, "T"); p_luaL_unref(L, -1, ref); p_lua_settop(L, -2); }
                        got[v] = -ref;
                    }
                } else if (op < 94) {                                           // unref of LUA_NOREF / LUA_REFNIL: no-op
                    p_luaL_unref(L, REGISTRY, r.below(2) ? -2 : -1);
                } else if (op < 98) {
                    p_lua_gc(L, GCSTEP, r.below(4));                           // collector progress (barriers matter)
                } else {
                    p_lua_getfield(L, GLOBALS, "garbage"); p_lua_pushinteger(L, 50 + r.below(400)); p_lua_pcall(L, 1, 0, 0);
                }
                if (k == nOps / 2) {                                            // once: T's free-list head as a numeric string
                    p_lua_getfield(L, GLOBALS, "T"); p_lua_rawgeti(L, -1, 0);
                    if (p_lua_type(L, -1) == TNUMBER) { char b[32]; sprintf_s(b, "%g", p_lua_tonumber(L, -1)); p_lua_settop(L, -2); p_lua_pushstring(L, b); p_lua_rawseti(L, -2, 0); }
                    else p_lua_settop(L, -2);
                    p_lua_settop(L, -2);
                }
                ops++;
            }
            if (got[0] > 0) refsMade++; else if (got[0] < 0) unrefs++;
            if (got[0] != got[1]) { caseFail = true; firstDiff = k; break; }
            if ((k % 997) == 0 || k == nOps - 1) {
                checkpoints++;
                std::string a = snapshot(S[0]), b = snapshot(S[1]);
                if (a != b) {
                    caseFail = true; firstDiff = k;
                    if (fails < 2) {
                        size_t d = 0; while (d < a.size() && d < b.size() && a[d] == b[d]) d++;
                        size_t from = d > 200 ? d - 200 : 0;
                        printf("snapshot diff seed %d op %d at char %zu of %zu/%zu\n  A ...%.400s\n  B ...%.400s\n", seed, k, d, a.size(), b.size(), a.c_str() + from, b.c_str() + from);
                    }
                    break;
                }
            }
        }
        if (!caseFail) {                                                        // full GC: same finalizers, same survivors
            for (int v = 0; v < 2; v++) { p_radiant_fastref(v); p_lua_gc(S[v], GCCOLLECT, 0); }
            if (snapshot(S[0]) != snapshot(S[1])) { caseFail = true; firstDiff = nOps; }
        }
        cases++; if (caseFail) { fails++; if (fails <= 3) printf("DIFF seed %d at op %d\n", seed, firstDiff); }
        p_radiant_fastref(0);
        p_lua_close(S[0]); p_lua_close(S[1]);
    }
    printf("%d cases, %d differences (%lld ops, %lld refs, %lld unrefs, %lld checkpoints)\n", cases, fails, ops / 2, refsMade, unrefs, checkpoints);

    // timing: registry with 2 M refs (like the game's ~2 M-slot registry), then luabind-like nested LIFO ref / unref
    for (int mode = 0; mode < 2; mode++) {
        p_radiant_fastref(mode);
        lua_State* L = p_luaL_newstate(); p_luaL_openlibs(L);
        std::vector<int> keep; keep.reserve(2000000);
        for (int i = 0; i < 2000000; i++) { p_lua_pushnumber(L, i); keep.push_back(p_luaL_ref(L, REGISTRY)); }
        for (int i = 0; i < 2000000; i += 3) p_luaL_unref(L, REGISTRY, keep[i]);   // a free list spread over the array
        p_lua_createtable(L, 0, 0); const int tbl = p_lua_gettop(L);
        LARGE_INTEGER f, t0, t1; QueryPerformanceFrequency(&f); QueryPerformanceCounter(&t0);
        int stackRefs[16]; long long n = 0;
        for (int it = 0; it < 1000000; it++) {
            const int depth = 1 + (it % 12);
            for (int d = 0; d < depth; d++) { p_lua_pushvalue(L, tbl); stackRefs[d] = p_luaL_ref(L, REGISTRY); p_lua_rawgeti(L, REGISTRY, stackRefs[d]); p_lua_settop(L, -2); n++; }
            for (int d = depth - 1; d >= 0; d--) p_luaL_unref(L, REGISTRY, stackRefs[d]);
        }
        QueryPerformanceCounter(&t1);
        const double ms = (t1.QuadPart - t0.QuadPart) * 1000.0 / f.QuadPart;
        printf("timing fast_ref=%d: %lld ref + push + unref in %.1f ms = %.1f ns each\n", mode, n, ms, ms * 1e6 / n);
        p_lua_close(L);
    }
    p_radiant_fastref(0);
    printf(fails ? "FAIL\n" : "PASS\n");
    return fails ? 1 : 0;
}
