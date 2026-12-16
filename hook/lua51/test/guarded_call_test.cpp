// guarded_call_test.cpp - ai_call_guard (hook\src\ai_call_guard.h + our Lua DLL's radiant_guarded_call, src\ldo.c).
// Run by guarded_call_test.ps1:
//   guarded_call_test.exe <lua dll> checks [stonehearthd.dll]   every check below in one process; exit 0 = all passed
//   guarded_call_test.exe <lua dll> plain                       the same error through the engine's plain lua_call: the
//                                                               panic function runs and the process ends (exit 1)
#include <windows.h>
#include <cstdio>
#include <cstring>
#include <string>
static std::string g_log;                                  // every LPR_LOG line
static void log_line(const char* s) { g_log += s; g_log += '\n'; }
#define LPR_LOG(...) do { char b_[1200]; snprintf(b_, sizeof(b_), __VA_ARGS__); log_line(b_); } while (0)
#include "../../src/ai_call_guard.h"

using lpr::lua_State;
typedef acg::lua_CFunction CFn;
#define API(ret, name, args) typedef ret (*name##_t) args; static name##_t p_##name;
API(lua_State*, luaL_newstate, (void))
API(void, luaL_openlibs, (lua_State*))
API(int, luaL_loadbuffer, (lua_State*, const char*, size_t, const char*))
API(void, lua_call, (lua_State*, int, int))
API(int, lua_pcall, (lua_State*, int, int, int))
API(CFn, lua_atpanic, (lua_State*, CFn))
API(int, lua_gettop, (lua_State*))
API(int, lua_type, (lua_State*, int))
API(void, lua_pushcclosure, (lua_State*, CFn, int))
API(void, lua_setfield, (lua_State*, int, const char*))
API(void, lua_getfield, (lua_State*, int, const char*))
API(void, lua_pushstring, (lua_State*, const char*))
API(const char*, lua_tolstring, (lua_State*, int, size_t*))
API(double, lua_tonumber, (lua_State*, int))
API(int, lua_error, (lua_State*))
API(void, lua_settop, (lua_State*, int))
API(void, lua_pushnumber, (lua_State*, double))
API(lua_State*, lua_newthread, (lua_State*))
API(int, lua_gc, (lua_State*, int, int))
static HMODULE g_dll;
static int g_missing;
template <class T> static void res(T& p, const char* n) { p = (T)GetProcAddress(g_dll, n); if (!p) { printf("MISSING EXPORT %s\n", n); g_missing++; } }
static int g_fails, g_checks;
static void check(bool ok, const char* what) { g_checks++; if (!ok) g_fails++; printf("%s %s\n", ok ? "ok  " : "FAIL", what); }
static const int kG = -10002;
static int count_of(const std::string& s, const char* w) { int n = 0; for (size_t p = 0; (p = s.find(w, p)) != std::string::npos; p++) n++; return n; }

static int panic_standin(lua_State*) { printf("PANIC (engine stand-in)\n"); fflush(stdout); return 0; }
static void load(lua_State* L, const char* code, const char* name) {
    if (p_luaL_loadbuffer(L, code, strlen(code), name) != 0) { printf("LOAD FAILED %s\n", p_lua_tolstring(L, -1, nullptr)); exit(3); }
}
static void define(lua_State* L) {                         // the test's actions + a _host stand-in that records reports
    load(L, "reports = {}\n"
            "_host = { report_error = function(self, msg) assert(self == _host); reports[#reports + 1] = msg end }\n"
            "function ok_action(a, b, c, d) got = { a, b, c, d }; return 1, 2, 3 end\n"
            "function inner(item)\n  return item:get_id()\nend\n"
            "function start_thinking(self, ai, entity, args)\n  before = (before or 0) + 1\n  local x = inner(args)\n  after = true\nend\n"
            "function table_error() error({ message = 'boom' }) end\n"
            "function deep() return 1 + deep() end\n"
            "function nested() local ok, e = pcall(inner, nil); caught = e; inner(nil) end\n", "@mods/test/actions.lua");
    p_lua_call(L, 0, 0);
}
// what the engine does: the method and its 4 arguments on the stack, then the call under test
static void engine_call(lua_State* L, const char* method) {
    p_lua_getfield(L, kG, method);
    p_lua_pushstring(L, "self"); p_lua_pushstring(L, "ai"); p_lua_pushnumber(L, 42); p_lua_pushnumber(L, 7);
    acg::call(L, 4, 0);
}
static std::string gstr(lua_State* L, const char* expr) {  // an expression's value as text
    std::string code = std::string("return tostring(") + expr + ")";
    load(L, code.c_str(), "=expr"); p_lua_call(L, 0, 1);
    std::string r = p_lua_tolstring(L, -1, nullptr); p_lua_settop(L, -2); return r;
}
struct Foreign { int x; };
static int c_throw_foreign(lua_State*) { throw Foreign{ 5 }; }
static int c_nothing(lua_State*) { return 0; }
static int c_engine_call(lua_State* L) {                   // the engine called from Lua: a protected call may be above
    const char* m = p_lua_tolstring(L, 1, nullptr);
    engine_call(L, m);
    p_lua_pushstring(L, "returned"); return 1;
}

static void checks(const char* eng) {
    check(strcmp(lpr::install(g_dll), "OFF") != 0 && strncmp(lpr::install(g_dll), "ON", 2) == 0, "the panic report is installed");
    const char* why = acg::bind(g_dll);
    check(why == nullptr, why ? why : "the guard binds to the DLL");
    if (why) return;
    lua_State* L = p_luaL_newstate(); p_luaL_openlibs(L); p_lua_atpanic(L, panic_standin); define(L);
    p_lua_pushstring(L, "below 1"); p_lua_pushstring(L, "below 2");
    const int top = p_lua_gettop(L);
    auto stack_same = [&] { return p_lua_gettop(L) == top && !strcmp(p_lua_tolstring(L, top, nullptr), "below 2") && !strcmp(p_lua_tolstring(L, top - 1, nullptr), "below 1"); };

    engine_call(L, "ok_action");
    check(stack_same() && acg::g_caught == 0, "no error: the stack is as before, no error counted");
    check(acg::g_bare == 1 && count_of(g_log, "outside any protected call (1 so far;") == 1, "no error: one call without protection counted, logged once");
    check(gstr(L, "got[1]..got[2]..got[3]..got[4]") == "selfai427", "no error: the method got its 4 arguments");

    engine_call(L, "start_thinking");
    check(stack_same(), "error outside any protected call: the game goes on, the stack is as before");
    check(gstr(L, "before") == "1" && gstr(L, "after") == "nil", "error: the method stopped at the error");
    check(acg::g_caught == 1 && count_of(g_log, "(without this guard the game would end here; 1 so far)") == 1, "error: logged once");
    check(g_log.find("mods/test/actions.lua:5: attempt to index local 'item' (a number value)") != std::string::npos, "error: its text is logged");
    check(g_log.find("#1 mods/test/actions.lua:5 (Lua global inner)") != std::string::npos && g_log.find("#2 mods/test/actions.lua:9 (Lua") != std::string::npos,
          "error: its Lua stack is logged, from the failing function on");
    check(gstr(L, "#reports") == "1" && gstr(L, "reports[1]").find("actions.lua:5: attempt to index") != std::string::npos, "error: the game's report_error got the text");
    printf("%s", g_log.c_str()); g_log.clear();

    engine_call(L, "ok_action"); engine_call(L, "start_thinking");
    check(stack_same() && acg::g_caught == 2 && gstr(L, "before") == "2", "after an error: the next calls and the next error work the same");
    g_log.clear();
    engine_call(L, "table_error");
    check(stack_same() && g_log.find("ai call guard:   .message = string \"boom\"") != std::string::npos, "a table as the error: its message is logged");
    g_log.clear();
    engine_call(L, "nested");
    check(stack_same() && acg::g_caught == 4 && gstr(L, "caught ~= nil") == "true", "a pcall inside the method catches its own error; only the one it lets out is ours");
    g_log.clear();
    engine_call(L, "deep");
    check(stack_same() && acg::g_caught == 5 && g_log.find("stack overflow") != std::string::npos, "endless recursion: caught (stack overflow)");
    printf("     %s", g_log.substr(0, g_log.find(0x0A) + 1).c_str());
    g_log.clear(); engine_call(L, "ok_action");
    check(stack_same() && g_log.empty(), "endless recursion: the state still works");
    for (int i = 0; i < 200; i++) engine_call(L, "start_thinking");
    check(acg::g_caught == 205 && count_of(g_log, "without this guard") == 2, "200 more errors: 2 reports (number 10 and 100)");
    g_log.clear();

    // no _host, and a report_error that fails
    const LONG was = acg::g_caught; acg::g_caught = 0;
    load(L, "host_was = _host; _host = nil", "=nohost"); p_lua_call(L, 0, 0);
    engine_call(L, "start_thinking");
    check(stack_same() && acg::g_caught == 1 && g_log.find("report failed") == std::string::npos, "no _host: caught and logged all the same");
    load(L, "_host = { report_error = function() error('again') end }", "=badhost"); p_lua_call(L, 0, 0);
    g_log.clear(); engine_call(L, "start_thinking");
    check(stack_same() && acg::g_caught == 2 && g_log.find("the game's own error report failed") != std::string::npos, "a failing report_error: caught");
    load(L, "_host = host_was", "=host"); p_lua_call(L, 0, 0);
    g_log.clear(); acg::g_caught = was;

    const LONG bare = acg::g_bare;
    // a protected call above: exactly lua_call
    p_lua_pushcclosure(L, c_engine_call, 0); p_lua_setfield(L, kG, "engine_call");
    load(L, "prot_ok, prot_err = pcall(engine_call, 'start_thinking')\nfine_ok, fine_ret = pcall(engine_call, 'ok_action')", "@mods/test/prot.lua");
    check(p_lua_pcall(L, 0, 0, 0) == 0 && stack_same(), "pcall above: the test ran");
    check(gstr(L, "prot_ok") == "false" && gstr(L, "prot_err").find("actions.lua:5: attempt to index") != std::string::npos, "pcall above: the error reaches that pcall unchanged");
    check(gstr(L, "fine_ok") == "true" && gstr(L, "fine_ret") == "returned", "pcall above: a method without an error");
    check(acg::g_caught == was && acg::g_bare == bare && g_log.empty(), "pcall above: the guard neither counts nor logs");
    load(L, "local co = coroutine.create(function() engine_call('start_thinking') end)\nco_ok, co_err = coroutine.resume(co)", "@mods/test/co.lua");
    p_lua_call(L, 0, 0);
    check(gstr(L, "co_ok") == "false" && gstr(L, "co_err").find("attempt to index") != std::string::npos && acg::g_caught == was, "inside a coroutine (an AI thread): the error ends that coroutine, as before");
    lua_State* T = p_lua_newthread(L);
    engine_call(T, "start_thinking");
    check(p_lua_gettop(T) == 0 && acg::g_caught == was + 1, "another Lua thread without a protected call: caught");
    p_lua_settop(L, top); g_log.clear();

    // a C++ exception that is no Lua error passes through, and the guard still works afterwards
    p_lua_pushcclosure(L, c_throw_foreign, 0); p_lua_setfield(L, kG, "throw_foreign");
    bool passed = false;
    try { engine_call(L, "throw_foreign"); } catch (Foreign& f) { passed = f.x == 5; }
    check(passed, "an engine C++ exception passes through");
    p_lua_settop(L, top);
    const LONG c0 = acg::g_caught;
    engine_call(L, "start_thinking");
    check(acg::g_caught == c0 + 1, "after such an exception the next Lua error is still caught");
    p_lua_settop(L, top); g_log.clear();

    // no garbage: the collector's timing stays as it was
    p_lua_pushcclosure(L, c_nothing, 0); p_lua_setfield(L, kG, "nothing");
    engine_call(L, "nothing");
    p_lua_gc(L, 2, 0); p_lua_gc(L, 0, 0);                  // collect, stop
    const int kb0 = p_lua_gc(L, 3, 0), b0 = p_lua_gc(L, 4, 0);
    for (int i = 0; i < 1000000; i++) engine_call(L, "nothing");
    const int kb1 = p_lua_gc(L, 3, 0), b1 = p_lua_gc(L, 4, 0);
    char t[120]; snprintf(t, sizeof(t), "1,000,000 calls allocate nothing (%d bytes)", (kb1 - kb0) * 1024 + b1 - b0);
    check(kb0 == kb1 && b0 == b1, t);
    LARGE_INTEGER f, a, b; QueryPerformanceFrequency(&f);
    auto run = [&](bool guard) { QueryPerformanceCounter(&a); for (int i = 0; i < 1000000; i++) { p_lua_getfield(L, kG, "nothing"); for (int k = 0; k < 4; k++) p_lua_pushnumber(L, k); if (guard) acg::call(L, 4, 0); else p_lua_call(L, 4, 0); } QueryPerformanceCounter(&b); return (double)(b.QuadPart - a.QuadPart) * 1e3 / f.QuadPart; };
    run(false); const double plain = run(false), guarded = run(true);
    printf("     cost: %.0f ns per call plain, %.0f ns guarded\n", plain, guarded);

    if (eng) {                                             // the engine's own bytes
        HMODULE e = LoadLibraryExA(eng, nullptr, DONT_RESOLVE_DLL_REFERENCES);
        check(e != nullptr, "stonehearthd.dll opened");
        if (e) {
            const uint8_t* p = (const uint8_t*)e;
            check(acg::site_ok(p), "the engine's call site has the expected bytes");
            check(p + acg::kRvaCall + 5 + *(const int32_t*)(p + acg::kRvaCall + 1) == p + acg::kRvaLuaCallThunk, "it calls the lua_call thunk");
            const uint8_t* slot = p + acg::kRvaLuaCallThunk + 6 + *(const int32_t*)(p + acg::kRvaLuaCallThunk + 2);
            const IMAGE_NT_HEADERS64* nt = (const IMAGE_NT_HEADERS64*)(p + ((const IMAGE_DOS_HEADER*)p)->e_lfanew);
            const IMAGE_IMPORT_DESCRIPTOR* d = (const IMAGE_IMPORT_DESCRIPTOR*)(p + nt->OptionalHeader.DataDirectory[1].VirtualAddress);
            std::string name;
            for (; d->Name; d++) {
                const uint64_t* names = (const uint64_t*)(p + d->OriginalFirstThunk); const uint8_t* iat = p + d->FirstThunk;
                for (size_t i = 0; names[i]; i++) if (iat + i * 8 == slot && !(names[i] >> 63)) name = std::string((const char*)(p + d->Name)) + "!" + (const char*)(p + (uint32_t)names[i] + 2);
            }
            check(name == "lua-5.1.5.dll!lua_call", ("the thunk is " + name).c_str());
        }
    }
}

int main(int argc, char** argv) {
    if (argc < 3) { printf("usage: guarded_call_test.exe <lua dll> checks|plain [stonehearthd.dll]\n"); return 2; }
    g_dll = LoadLibraryA(argv[1]); if (!g_dll) { printf("load failed\n"); return 2; }
#define R(n) res(p_##n, #n)
    R(luaL_newstate); R(luaL_openlibs); R(luaL_loadbuffer); R(lua_call); R(lua_pcall); R(lua_atpanic); R(lua_gettop); R(lua_type);
    R(lua_pushcclosure); R(lua_setfield); R(lua_getfield); R(lua_pushstring); R(lua_tolstring); R(lua_tonumber); R(lua_error);
    R(lua_settop); R(lua_pushnumber); R(lua_newthread); R(lua_gc);
    if (g_missing) return 2;
    if (!strcmp(argv[2], "plain")) {
        lua_State* L = p_luaL_newstate(); p_luaL_openlibs(L); p_lua_atpanic(L, panic_standin); define(L);
        p_lua_getfield(L, kG, "start_thinking");
        for (int i = 0; i < 4; i++) p_lua_pushnumber(L, i);
        fflush(stdout); p_lua_call(L, 4, 0);
        printf("NOT REACHED\n"); return 4;
    }
    checks(argc > 3 ? argv[3] : nullptr);
    printf("%d checks, %d failed\n", g_checks, g_fails);
    return g_fails ? 1 : 0;
}
