// heap_census_test.cpp - offline test of our lua dll's radiant_heapcensus (native\lua51\src\lradiant_census.c).
// Usage: heap_census_test.exe <path to a lua-5.1.5.dll copy with the export>   (prints PASS / FAIL lines, exit 0 = all pass)
// Builds a state with known objects and checks the census groups them as expected:
//   3000 instances of a class registered in package.loaded ('test.census_class')   -> table_mt test.census_class 3000
//   2000 plain tables {_duration,_expire_time,_fn,_repeating}                       -> table_shape ... 2000
//   1500 closures from one definition site (=census_test, line of `return function`) -> lua_closure =census_test:<line> 1500
//   strings, userdata (newproxy) counted in the totals
// Then drops half of each and steps the incremental GC in small steps, taking a census after every step: no crash, the
// sweep states seen, and the counts always between the live and the earlier number (dead objects in a sweep are skipped).
#include <windows.h>
#include <stdio.h>
#include <string.h>
#include <string>
#include <vector>

typedef void* (*newstate_t)();
typedef void (*openlibs_t)(void*);
typedef int (*loadbuffer_t)(void*, const char*, size_t, const char*);
typedef int (*pcall_t)(void*, int, int, int);
typedef const char* (*tolstring_t)(void*, int, size_t*);
typedef void (*close_t)(void*);
typedef int (*census_t)(void*, char*, int, int);

static int g_fail;
static void check(bool ok, const char* what, const std::string& detail = "") {
    printf("%s %s%s%s\n", ok ? "PASS" : "FAIL", what, detail.empty() ? "" : ": ", detail.c_str());
    if (!ok) g_fail++;
}
// count of the line "<section>\t<key>\t<count>..." in a census text, or -1
static long long find_count(const std::string& text, const std::string& section, const std::string& key) {
    std::string pat = "\n" + section + "\t" + key + "\t";
    size_t p = text.find(pat);
    if (p == std::string::npos) return -1;
    return _atoi64(text.c_str() + p + pat.size());
}
static int find_gcstate(const std::string& text) {
    size_t p = text.find("gcstate ");
    return p == std::string::npos ? -1 : atoi(text.c_str() + p + 8);
}

int main(int argc, char** argv) {
    if (argc < 2) { printf("usage: heap_census_test.exe <lua-5.1.5.dll>\n"); return 2; }
    HMODULE lua = LoadLibraryA(argv[1]);
    if (!lua) { printf("FAIL cannot load %s (%lu)\n", argv[1], GetLastError()); return 1; }
    auto newstate = (newstate_t)GetProcAddress(lua, "luaL_newstate");
    auto openlibs = (openlibs_t)GetProcAddress(lua, "luaL_openlibs");
    auto loadbuffer = (loadbuffer_t)GetProcAddress(lua, "luaL_loadbuffer");
    auto pcall = (pcall_t)GetProcAddress(lua, "lua_pcall");
    auto tolstring = (tolstring_t)GetProcAddress(lua, "lua_tolstring");
    auto closef = (close_t)GetProcAddress(lua, "lua_close");
    auto census = (census_t)GetProcAddress(lua, "radiant_heapcensus");
    check(newstate && openlibs && loadbuffer && pcall && tolstring && closef, "lua exports found");
    check(census != nullptr, "radiant_heapcensus exported");
    if (g_fail) return 1;
    void* L = newstate(); openlibs(L);
    auto run = [&](const char* code) {
        if (loadbuffer(L, code, strlen(code), "=census_test") != 0 || pcall(L, 0, 0, 0) != 0) {
            printf("FAIL lua error: %s\n", tolstring(L, -1, nullptr)); g_fail++; return false;
        }
        return true;
    };
    // line numbers matter: `return function` is on line 4 of this chunk
    const char* setup =
        "local Cls = {}; Cls.__index = Cls; package.loaded['test.census_class'] = Cls\n"   // 1
        "keep_i, keep_s, keep_c, keep_u, keep_str = {}, {}, {}, {}, {}\n"                 // 2
        "local function mk(i)\n"                                                           // 3
        "   return function() return i end\n"                                              // 4
        "end\n"                                                                            // 5
        "for i = 1, 3000 do keep_i[i] = setmetatable({ a = i }, Cls) end\n"
        "for i = 1, 2000 do keep_s[i] = { _duration = i, _expire_time = i, _fn = true, _repeating = false } end\n"
        "for i = 1, 1500 do keep_c[i] = mk(i) end\n"
        "for i = 1, 800 do keep_u[i] = newproxy(true) end\n"
        "for i = 1, 700 do keep_str[i] = 'census_str_' .. i end\n"
        "collectgarbage('collect')\n";
    if (!run(setup)) return 1;
    std::vector<char> buf(8 << 20);
    int n = census(L, buf.data(), (int)buf.size(), 150);
    check(n > 0, "census returns text", std::to_string(n));
    std::string t = "\n" + std::string(buf.data(), n > 0 ? n : 0);
    long long ci = find_count(t, "table_mt", "test.census_class");
    long long cs = find_count(t, "table_shape", "{_duration,_expire_time,_fn,_repeating}");
    long long cc = find_count(t, "lua_closure", "=census_test:4");
    check(ci == 3000, "3000 class instances by package.loaded name", std::to_string(ci));
    check(cs == 2000, "2000 plain tables by key shape", std::to_string(cs));
    check(cc == 1500, "1500 closures by definition site =census_test:4", std::to_string(cc));
    check(t.find("upvalues 1500") != std::string::npos, "the closures' upvalue count");
    check(t.find("\ntotal\tstrings\t") != std::string::npos && t.find("\ntotal\tuserdata\t") != std::string::npos, "totals lines");
    long long nu = 0; { size_t p = t.find("\ntotal\tuserdata\t"); if (p != std::string::npos) nu = _atoi64(t.c_str() + p + 15); }
    check(nu >= 800, "userdata total >= 800", std::to_string(nu));
    check(find_gcstate(t) == 0, "after a full collect the GC is paused (gcstate 0)", std::to_string(find_gcstate(t)));
    // 300 closures held ONLY by registry refs (luaL_ref from C, like the engine's callbacks): both views show them
    {
        typedef void (*getfield_t)(void*, int, const char*); typedef void (*pushnumber_t)(void*, double); typedef int (*ref_t)(void*, int);
        auto getfield = (getfield_t)GetProcAddress(lua, "lua_getfield"); auto pushnumber = (pushnumber_t)GetProcAddress(lua, "lua_pushnumber");
        auto ref = (ref_t)GetProcAddress(lua, "luaL_ref");
        const char* regChunk = "function mkreg(i)\n   return function() return i * 2 end\nend\n";   // the inner function on line 2
        if (loadbuffer(L, regChunk, strlen(regChunk), "=census_reg") != 0 || pcall(L, 0, 0, 0) != 0) { printf("FAIL reg chunk\n"); g_fail++; }
        bool okRef = getfield && pushnumber && ref;
        for (int i = 0; okRef && i < 300; i++) {
            getfield(L, -10002 /* LUA_GLOBALSINDEX */, "mkreg"); pushnumber(L, i);
            if (pcall(L, 1, 1, 0) != 0) { okRef = false; break; }
            ref(L, -10000 /* LUA_REGISTRYINDEX */);   // pops the closure into the registry
        }
        check(okRef, "300 closures put into the registry with luaL_ref");
        run("collectgarbage('collect')");
        n = census(L, buf.data(), (int)buf.size(), 150);
        std::string tr = "\n" + std::string(buf.data(), n > 0 ? n : 0);
        long long rAll = find_count(tr, "lua_closure", "=census_reg:2"), rReg = find_count(tr, "reg_lua_closure", "=census_reg:2");
        check(rAll == 300 && rReg == 300, "registry-held closures: 300 in lua_closure and in reg_lua_closure", std::to_string(rAll) + " / " + std::to_string(rReg));
        check(find_count(tr, "reg_lua_closure", "=census_test:4") == -1, "closures held from Lua tables are not in the registry view");
    }
    // tiny top: still no crash, cut lists
    n = census(L, buf.data(), 64, 150);
    check(n == 63, "a small buffer is cut at cap - 1", std::to_string(n));
    // drop half, then step the GC with a census after every step
    if (!run("for i = 1, 1500 do keep_i[i] = nil end for i = 1, 1000 do keep_s[i] = nil end for i = 1, 750 do keep_c[i] = nil end collectgarbage('setpause', 100) collectgarbage('setstepmul', 100)")) return 1;
    bool seenSweep = false, rangeOk = true, allOk = true; int steps = 0; long long lastI = -2;
    for (; steps < 4000; steps++) {
        if (!run("collectgarbage('step', 1)")) { allOk = false; break; }
        n = census(L, buf.data(), (int)buf.size(), 150);
        if (n <= 0) { allOk = false; break; }
        t = "\n" + std::string(buf.data(), n);
        int st = find_gcstate(t);
        if (st == 2 || st == 3) seenSweep = true;
        long long i2 = find_count(t, "table_mt", "test.census_class"), s2 = find_count(t, "table_shape", "{_duration,_expire_time,_fn,_repeating}");
        long long c2 = find_count(t, "lua_closure", "=census_test:4");
        if (i2 < 1500 || i2 > 3000 || s2 < 1000 || s2 > 2000 || c2 < 750 || c2 > 1500) { rangeOk = false; printf("  step %d gcstate %d: %lld / %lld / %lld\n", steps, st, i2, s2, c2); }
        lastI = i2;
        if (seenSweep && st == 0 && i2 == 1500) break;   // a whole cycle went round
    }
    check(allOk, "a census after every GC step", std::to_string(steps) + " steps");
    check(seenSweep, "sweep states seen (dead objects skipped there)");
    check(rangeOk, "counts stay between live and the earlier number in every state");
    check(lastI == 1500, "after the cycle: 1500 instances", std::to_string(lastI));
    closef(L);
    printf("%s (%d failures)\n", g_fail ? "FAIL" : "ALL PASS", g_fail);
    return g_fail ? 1 : 0;
}
