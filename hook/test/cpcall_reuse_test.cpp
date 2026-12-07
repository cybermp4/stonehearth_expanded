// cpcall_reuse_test.cpp - offline test of cpcall_reuse (hook\lua51\src\lapi.c lua_cpcall on cached closures; exports
// radiant_cpcall_reuse / radiant_cpcall_stats) with a real Lua DLL and the REAL engine image's two cpcall callbacks.
// The engine (stonehearthd.dll, TDS 0x5C33BC76) is mapped as an image (LoadLibraryEx DONT_RESOLVE_DLL_REFERENCES), its
// lua-5.1.5.dll imports pointed at the DLL under test: the callbacks it passes to lua_cpcall (ILT 0x5975F -> 0x10318F0,
// ExecutionFrame ProtectedCall; ILT 0x39248 -> 0xFEA3D0, the event dispatcher) read the light userdata argument and
// call the std::function at +0x38 (vtable slot 2) with &L; the test gives them stand-in std::function objects.
// A transcript of everything the called code can see is written per run (statuses, error values, stack tops, the
// environment and function of the running closure, nesting, Coco yields inside a cpcall, abandoned coroutines, the engine
// callbacks (nested), Lua errors and C++ exceptions through lua_cpcall, environments released to the collector):
//   - a Lua DLL without radiant_cpcall_reuse (the original): its transcript is written to the file;
//   - our DLL: the transcript in modes 0, 1 and 2 must each equal the original's; then mode-1 checks (slots reused, a
//     slot per nesting level, released after errors and C++ exceptions, counters) and timing / bytes per call.
// Usage: cpcall_reuse_test.exe <stonehearthd.dll> <lua-5.1.5.dll> <transcript file>
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <cstdio>
#include <cstdint>
#include <cstring>
#include <cstdarg>
#include <string>
#include <set>
#include <algorithm>

struct lua_State;
typedef int (*cfn)(lua_State*);
struct lua_Debug { int event; const char *name, *namewhat, *what, *source; int currentline, nups, linedefined, lastlinedefined;
                   char short_src[60]; int i_ci; };
#define API(name, ret, ...) typedef ret (*name##_t)(__VA_ARGS__); static name##_t name;
API(luaL_newstate, lua_State*) API(luaL_openlibs, void, lua_State*) API(luaL_loadstring, int, lua_State*, const char*)
API(lua_pcall, int, lua_State*, int, int, int) API(lua_call, void, lua_State*, int, int) API(lua_cpcall, int, lua_State*, cfn, void*)
API(lua_pushcclosure, void, lua_State*, cfn, int) API(lua_setfenv, int, lua_State*, int) API(lua_getfenv, void, lua_State*, int)
API(lua_createtable, void, lua_State*, int, int) API(lua_pushvalue, void, lua_State*, int) API(lua_rawequal, int, lua_State*, int, int)
API(lua_settop, void, lua_State*, int) API(lua_gettop, int, lua_State*) API(lua_touserdata, void*, lua_State*, int)
API(lua_type, int, lua_State*, int) API(lua_tolstring, const char*, lua_State*, int, size_t*) API(lua_pushstring, void, lua_State*, const char*)
API(lua_error, int, lua_State*) API(lua_getstack, int, lua_State*, int, lua_Debug*) API(lua_getinfo, int, lua_State*, const char*, lua_Debug*)
API(lua_tocfunction, cfn, lua_State*, int) API(lua_topointer, const void*, lua_State*, int) API(lua_setfield, void, lua_State*, int, const char*)
API(lua_getfield, void, lua_State*, int, const char*) API(lua_newthread, lua_State*, lua_State*) API(lua_replace, void, lua_State*, int)
API(lua_yield, int, lua_State*, int) API(lua_gc, int, lua_State*, int, int) API(lua_pushnumber, void, lua_State*, double)
API(lua_tonumber, double, lua_State*, int) API(lua_xmove, void, lua_State*, lua_State*, int) API(lua_close, void, lua_State*)
API(lua_pushnil, void, lua_State*) API(lua_rawseti, void, lua_State*, int, int) API(lua_rawgeti, void, lua_State*, int, int)
API(lua_setmetatable, int, lua_State*, int)
typedef int (*reuse_t)(int);
typedef int (*stats_t)(unsigned long, unsigned long long*, int);
static reuse_t radiant_cpcall_reuse; static stats_t radiant_cpcall_stats;
static bool load_api(HMODULE lua) {
#define G(name) name = (name##_t)GetProcAddress(lua, #name); if (!name) { printf("missing %s\n", #name); return false; }
    G(luaL_newstate) G(luaL_openlibs) G(luaL_loadstring) G(lua_pcall) G(lua_call) G(lua_cpcall) G(lua_pushcclosure) G(lua_setfenv)
    G(lua_getfenv) G(lua_createtable) G(lua_pushvalue) G(lua_rawequal) G(lua_settop) G(lua_gettop) G(lua_touserdata) G(lua_type)
    G(lua_tolstring) G(lua_pushstring) G(lua_error) G(lua_getstack) G(lua_getinfo) G(lua_tocfunction) G(lua_topointer)
    G(lua_setfield) G(lua_getfield) G(lua_newthread) G(lua_replace) G(lua_yield) G(lua_gc) G(lua_pushnumber) G(lua_tonumber)
    G(lua_xmove) G(lua_close) G(lua_pushnil) G(lua_rawseti) G(lua_rawgeti) G(lua_setmetatable)
#undef G
    radiant_cpcall_reuse = (reuse_t)GetProcAddress(lua, "radiant_cpcall_reuse");
    radiant_cpcall_stats = (stats_t)GetProcAddress(lua, "radiant_cpcall_stats");
    return true;
}
static const int REG = -10000, ENVIRON = -10001, GLOB = -10002;

static int g_fail, g_checks;
#define CHECK(c, ...) do { g_checks++; if (!(c)) { g_fail++; printf("  FAIL: "); printf(__VA_ARGS__); printf("\n"); } } while (0)
static std::string g_tr;
static bool g_echo;                                        // CPC_ECHO=1: each transcript line also to stderr as it is made
static void tr(const char* fmt, ...) {
    char b[512]; va_list a; va_start(a, fmt); vsnprintf(b, sizeof b, fmt, a); va_end(a);
    g_tr += b; g_tr += '\n';
    if (g_echo) fprintf(stderr, "%s\n", b);
}

// ---- the engine image ----------------------------------------------------------------------------------------------------
static uint8_t* E;
static const uint32_t kRvaCbFrame = 0x5975F, kRvaCbEvent = 0x39248;   // ILT thunks of the two engine cpcall callbacks
static void unresolved_import() { printf("FATAL: the engine called an import the test does not provide\n"); fflush(stdout); ExitProcess(2); }
static int resolve_imports(HMODULE eng, HMODULE lua) {
    auto base = (uint8_t*)eng;
    auto nt = (IMAGE_NT_HEADERS64*)(base + ((IMAGE_DOS_HEADER*)base)->e_lfanew);
    auto& dir = nt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_IMPORT];
    HMODULE k32 = GetModuleHandleA("kernel32.dll");
    int missing = 0;
    for (auto imp = (IMAGE_IMPORT_DESCRIPTOR*)(base + dir.VirtualAddress); imp->Name; imp++) {
        const char* dll = (const char*)(base + imp->Name);
        HMODULE src = !_stricmp(dll, "lua-5.1.5.dll") ? lua : !_stricmp(dll, "KERNEL32.dll") ? k32 : nullptr;
        auto names = (IMAGE_THUNK_DATA64*)(base + imp->OriginalFirstThunk);
        auto iat = (IMAGE_THUNK_DATA64*)(base + imp->FirstThunk);
        for (; names->u1.AddressOfData; names++, iat++) {
            FARPROC p = nullptr;
            if (src) p = IMAGE_SNAP_BY_ORDINAL64(names->u1.Ordinal) ? GetProcAddress(src, (LPCSTR)(names->u1.Ordinal & 0xFFFF))
                                                                   : GetProcAddress(src, (const char*)((IMAGE_IMPORT_BY_NAME*)(base + names->u1.AddressOfData))->Name);
            if (src && !p) missing++;
            DWORD old; VirtualProtect(&iat->u1.Function, 8, PAGE_READWRITE, &old);
            iat->u1.Function = (ULONGLONG)(p ? (void*)p : (void*)unresolved_import);
            VirtualProtect(&iat->u1.Function, 8, old, &old);
        }
    }
    return missing;
}
// stand-in std::function: the engine callback calls vtable slot 2 (_Do_call) with (impl, &L)
struct FakeFunc { void** vt; int id; };
struct FakeUd { uint8_t pad[0x38]; FakeFunc* fn; };
static void ff_do_call(FakeFunc* self, lua_State** pL);
static void* g_ffVt[4] = { nullptr, nullptr, (void*)ff_do_call, nullptr };

// ---- helpers -------------------------------------------------------------------------------------------------------------
static void push_own(lua_State* L) { lua_Debug ar; memset(&ar, 0, sizeof ar); lua_getstack(L, 0, &ar); lua_getinfo(L, "f", &ar); }
static int own_nups(lua_State* L) { lua_Debug ar; memset(&ar, 0, sizeof ar); lua_getstack(L, 0, &ar); lua_getinfo(L, "u", &ar); return ar.nups; }
static int env_is(lua_State* L, const char* key) { lua_getfield(L, REG, key); const int r = lua_rawequal(L, ENVIRON, -1); lua_settop(L, -2); return r; }
static int own_env_is(lua_State* L, const char* key) {   // the running closure's environment (getfenv of the function itself)
    push_own(L); lua_getfenv(L, -1); lua_getfield(L, REG, key);
    const int r = lua_rawequal(L, -1, -2); lua_settop(L, -4); return r;
}
static int own_is(lua_State* L, cfn f) { push_own(L); const int r = lua_tocfunction(L, -1) == f; lua_settop(L, -2); return r; }
static const char* str(lua_State* L, int i) { const char* s = lua_tolstring(L, i, nullptr); return s ? s : "(not a string)"; }
static void new_table(lua_State* L, const char* key) { lua_createtable(L, 0, 0); lua_setfield(L, REG, key); }
static void track_weak(lua_State* L, const char* key, int slot) {   // registry.W[slot] = registry[key] (W has weak values)
    lua_getfield(L, REG, "W"); lua_getfield(L, REG, key); lua_rawseti(L, -2, slot); lua_settop(L, -2);
}
static int weak_alive(lua_State* L, int slot) { lua_getfield(L, REG, "W"); lua_rawgeti(L, -1, slot); const int r = lua_type(L, -1) != 0; lua_settop(L, -3); return r; }
static void full_gc(lua_State* L) {   // two full collections, each cycle finished (a full collection may leave its sweep)
    for (int k = 0; k < 2; k++) { lua_gc(L, 2, 0); for (int i = 0; i < 100000 && !lua_gc(L, 5, 0); i++) {} }
}
static void set_c(lua_State* L, const char* name, cfn f, const char* envKey) {   // global C closure with an environment
    lua_pushcclosure(L, f, 0);
    if (envKey) { lua_getfield(L, REG, envKey); lua_setfenv(L, -2); }
    lua_setfield(L, GLOB, name);
}
static int run(lua_State* L, const char* code, const char* what) {
    const int top = lua_gettop(L);
    int st = luaL_loadstring(L, code);
    if (!st) st = lua_pcall(L, 0, 1, 0);
    tr("%s: status %d, result %s", what, st, str(L, -1));
    lua_settop(L, top);
    return st;
}

// ---- called under lua_cpcall --------------------------------------------------------------------------------------------
static char g_udMark;
static int f_basic(lua_State* L) {
    tr("  basic: top %d, arg type %d (%s), ENVIRONINDEX = globals %d, own function %d, upvalues %d, own env = globals %d",
       lua_gettop(L), lua_type(L, 1), lua_touserdata(L, 1) == &g_udMark ? "the ud" : "other", lua_rawequal(L, ENVIRON, GLOB),
       own_is(L, f_basic), own_nups(L), own_env_is(L, "G"));
    lua_pushstring(L, "r1"); lua_pushstring(L, "r2");
    return 2;                                              // (lua_cpcall drops results)
}
static int f_env(lua_State* L) {
    const char* key = (const char*)lua_touserdata(L, 1);
    tr("  env %s: ENVIRONINDEX %d, own env %d, own function %d", key, env_is(L, key), own_env_is(L, key), own_is(L, f_env));
    return 0;
}
static int f_err(lua_State* L) { lua_pushstring(L, "boom"); return lua_error(L); }
static int f_errtab(lua_State* L) { lua_getfield(L, REG, "ERRT"); return lua_error(L); }
static int f_errnum(lua_State* L) { lua_pushnumber(L, 7); return lua_error(L); }
static int f_luaerr(lua_State* L) { luaL_loadstring(L, "error('lua side', 0)"); lua_call(L, 0, 0); return 0; }
static int f_arith(lua_State* L) { luaL_loadstring(L, "local t = {} return t + 1"); lua_call(L, 0, 0); return 0; }
static int f_yield_plain(lua_State* L) { return lua_yield(L, 0); }   // a thread without a C stack: an error inside the cpcall
static int f_gcstep(lua_State* L) {                        // allocation + collector steps inside the call
    for (int i = 0; i < 20; i++) { lua_createtable(L, 8, 8); lua_settop(L, -2); }
    lua_gc(L, 5, 1);
    return 0;
}

// a C closure (environment set by the test) that runs one lua_cpcall: cp_env(key) / cp_err(kind)
static int c_cp_env(lua_State* L) {
    const char* key = lua_tolstring(L, 1, nullptr);
    const int top = lua_gettop(L);
    const int st = lua_cpcall(L, f_env, (void*)key);
    tr("  cp_env(%s) returned %d, top %+d", key, st, lua_gettop(L) - top);
    return 0;
}
static int c_cp_err(lua_State* L) {
    const int kind = (int)lua_tonumber(L, 1);
    const cfn fs[5] = { f_err, f_errtab, f_errnum, f_luaerr, f_arith };
    const int top = lua_gettop(L);
    const int st = lua_cpcall(L, fs[kind], nullptr);
    lua_getfield(L, REG, "ERRT");
    tr("  cp_err(%d) returned %d, top %+d, error %s, error is ERRT %d", kind, st, lua_gettop(L) - 1 - top,
       lua_type(L, -2) == 4 || lua_type(L, -2) == 3 ? str(L, -2) : "(table)", lua_rawequal(L, -1, -2));
    lua_settop(L, top);
    return 0;
}
// the churn's quiet variant: counts calls that see another environment / function instead of writing lines
static int g_bad;
static int f_envq(lua_State* L) {
    const char* key = (const char*)lua_touserdata(L, 1);
    if (!env_is(L, key) || !own_env_is(L, key) || !own_is(L, f_envq)) g_bad++;
    return 0;
}
static int c_cp_quiet(lua_State* L) { lua_pushnumber(L, lua_cpcall(L, f_envq, (void*)lua_tolstring(L, 1, nullptr))); return 1; }
static int c_bad(lua_State* L) { lua_pushnumber(L, g_bad); return 1; }
static int c_cp_gc(lua_State* L) { lua_pushnumber(L, lua_cpcall(L, f_gcstep, nullptr)); return 1; }

// nesting: f_nest at depth d is called (lua_cpcall) from a C closure whose environment is registry["N<d>"]
static const void* g_nestSeen[32];
static int g_nestErr;
static int f_nest(lua_State* L);
static int c_nest_step(lua_State* L) {
    const int d = (int)lua_tonumber(L, 1);
    lua_pushnumber(L, lua_cpcall(L, f_nest, (void*)(intptr_t)d));
    return 1;
}
static int f_nest(lua_State* L) {
    const int d = (int)(intptr_t)lua_touserdata(L, 1);
    char key[16]; sprintf_s(key, "N%d", d);
    lua_getfield(L, REG, key);                             // [2] this level's environment
    push_own(L);                                           // [3] this level's closure
    g_nestSeen[d] = lua_topointer(L, 3);
    const int envOk = lua_rawequal(L, ENVIRON, 2);
    int st = -1;
    if (d > 0) {
        char prev[16]; sprintf_s(prev, "N%d", d - 1);
        lua_pushcclosure(L, c_nest_step, 0); lua_getfield(L, REG, prev); lua_setfenv(L, -2);
        lua_pushnumber(L, d - 1);
        lua_call(L, 1, 1);
        st = (int)lua_tonumber(L, -1);
        lua_settop(L, 3);
    } else if (g_nestErr) {
        lua_pushstring(L, "deep"); lua_error(L);
    }
    // after the nested call: this level's closure still has this call's function and environment
    const int stillF = lua_tocfunction(L, 3) == f_nest;
    lua_getfenv(L, 3);
    const int stillEnv = lua_rawequal(L, -1, 2);
    tr("  nest %d: env %d, nested status %d, own closure afterwards: function %d, env %d, ENVIRONINDEX %d", d, envOk, st,
       stillF, stillEnv, lua_rawequal(L, ENVIRON, 2));
    return 0;
}

// Coco: a yield inside the cpcall (the coroutine's own C stack keeps the cpcall frame)
static int f_yield(lua_State* L) {
    const char* key = (const char*)lua_touserdata(L, 1);
    tr("  in the coroutine's cpcall (%s): ENVIRONINDEX %d, own env %d", key, env_is(L, key), own_env_is(L, key));
    lua_yield(L, 0);                                       // Coco: returns when resumed
    tr("  resumed (%s): ENVIRONINDEX %d, own function %d, own env %d", key, env_is(L, key), own_is(L, f_yield), own_env_is(L, key));
    return 0;
}
static int c_cp_yield(lua_State* L) {
    const char* key = lua_tolstring(L, 1, nullptr);
    const int st = lua_cpcall(L, f_yield, (void*)key);
    tr("  cp_yield(%s) returned %d", key, st);
    return 0;
}

// the engine callbacks: ExecutionFrame ProtectedCall (0x5975F) and the event dispatcher (0x39248)
static FakeFunc g_ff[8];
static FakeUd g_fud[8];
static const char* g_ffKey;
static lua_State* g_cbL;
static void ff_do_call(FakeFunc* self, lua_State** pL) {
    lua_State* L = *pL;
    const int top = lua_gettop(L);
    switch (self->id) {
    case 1: {                                              // ProtectedCall: environment, then the event dispatcher nested
        tr("  engine frame callback: same L %d, top %d, ENVIRONINDEX %d, own function = the engine's %d, own env %d", L == g_cbL,
           top, env_is(L, g_ffKey), own_is(L, (cfn)(E + kRvaCbFrame)), own_env_is(L, g_ffKey));
        const int st = lua_cpcall(L, (cfn)(E + kRvaCbEvent), &g_fud[2]);
        tr("  nested engine event callback returned %d; own function still the engine's %d, own env %d", st,
           own_is(L, (cfn)(E + kRvaCbFrame)), own_env_is(L, g_ffKey));
        break;
    }
    case 2:
        tr("  engine event callback: ENVIRONINDEX %d, own function = the engine's %d", env_is(L, g_ffKey), own_is(L, (cfn)(E + kRvaCbEvent)));
        break;
    }
}
// a C++ exception through lua_cpcall (luaD_rawrunprotected rethrows what is not a Lua error). Thrown from the test's own
// function: unwinding through the engine's frames needs the engine's CRT (its EH personality routine), which the mapped
// image never initialised - so Lua errors and C++ exceptions are not sent through the engine callbacks here.
static int f_cxx(lua_State* L) { push_own(L); lua_setfield(L, REG, "X4"); throw 42; }
static int c_cp_engine(lua_State* L) {                    // cp_engine(id, key): the ProtectedCall callback with stand-in id
    const int id = (int)lua_tonumber(L, 1);
    g_ffKey = lua_tolstring(L, 2, nullptr);
    g_cbL = L;
    const int top = lua_gettop(L);
    const int st = lua_cpcall(L, (cfn)(E + kRvaCbFrame), &g_fud[id]);
    tr("  cp_engine(%d) returned %d, top %+d%s%s", id, st, lua_gettop(L) - top, st ? ", error " : "", st ? str(L, -1) : "");
    lua_settop(L, top);
    return 0;
}

// ---- the transcript ------------------------------------------------------------------------------------------------------
static void transcript(lua_State* L) {
    lua_pushvalue(L, GLOB); lua_setfield(L, REG, "G");
    lua_createtable(L, 0, 0); lua_createtable(L, 0, 1); lua_pushstring(L, "v"); lua_setfield(L, -2, "__mode"); lua_setmetatable(L, -2);
    lua_setfield(L, REG, "W");
    const char* envs[] = { "E1", "E2", "E3", "EY", "EA", "ET", "EE", "EC", "ERRT" };
    for (const char* k : envs) new_table(L, k);
    for (int d = 0; d <= 12; d++) { char k[16]; sprintf_s(k, "N%d", d); new_table(L, k); }
    set_c(L, "cp_env1", c_cp_env, "E1"); set_c(L, "cp_env2", c_cp_env, "E2"); set_c(L, "cp_y", c_cp_yield, "EY");
    set_c(L, "cp_ya", c_cp_yield, "EA"); set_c(L, "cp_errE", c_cp_err, "EE"); set_c(L, "cp_gc", c_cp_gc, nullptr);
    set_c(L, "cp_engine", c_cp_engine, "EC"); set_c(L, "cp_main", c_cp_env, nullptr);
    set_c(L, "cpq1", c_cp_quiet, "E1"); set_c(L, "cpqG", c_cp_quiet, nullptr); set_c(L, "bad", c_bad, nullptr);
    g_bad = 0;

    // 1. from the thread's base level: globals; the argument; results dropped
    tr("1. base level");
    int top = lua_gettop(L);
    int st = lua_cpcall(L, f_basic, &g_udMark);
    tr("  status %d, top %+d", st, lua_gettop(L) - top);
    // 2. the environment of the calling C function, per call
    tr("2. environments");
    run(L, "cp_env1('E1') cp_env2('E2') cp_env1('E1') cp_main('G') cp_env2('E2')", "  calls");
    lua_pushcclosure(L, c_cp_env, 0); lua_getfield(L, REG, "E3"); lua_setfenv(L, -2); lua_pushstring(L, "E3"); lua_call(L, 1, 0);
    st = lua_cpcall(L, f_env, (void*)"G"); tr("  base level again: %d", st);
    // 3. a thread's base level uses that thread's globals
    tr("3. thread globals");
    lua_State* T = lua_newthread(L); lua_setfield(L, REG, "T3");
    new_table(L, "G2"); lua_getfield(L, REG, "G2"); lua_xmove(L, T, 1); lua_replace(T, GLOB);
    st = lua_cpcall(T, f_env, (void*)"G2"); tr("  thread: %d, top %d", st, lua_gettop(T));
    // 4. errors: status, error value, stack; the environment of a failed call is released (EE collected below)
    tr("4. errors");
    for (int k = 0; k < 5; k++) { lua_getfield(L, GLOB, "cp_errE"); lua_pushnumber(L, k); lua_call(L, 1, 0); }
    run(L, "local n = 0 for i = 1, 3 do cp_errE(0) n = n + 1 end cp_env1('E1') return n", "  after errors");
    // 5. nesting 12 deep (more than the 8 cached closures of a thread), then with an error at the bottom
    tr("5. nesting");
    for (int pass = 0; pass < 3; pass++) {
        g_nestErr = pass == 2;
        memset(g_nestSeen, 0, sizeof g_nestSeen);
        lua_pushcclosure(L, c_nest_step, 0); lua_getfield(L, REG, "N12"); lua_setfenv(L, -2); lua_pushnumber(L, 12);
        lua_call(L, 1, 1);
        std::set<const void*> seen(g_nestSeen, g_nestSeen + 13);
        tr("  pass %d: status %d, 13 levels on distinct closures %d", pass, (int)lua_tonumber(L, -1), (int)(seen.size() == 13 && !seen.count(nullptr)));
        lua_settop(L, -2);
    }
    // 6. Coco: yield inside the cpcall, the main thread's cpcall in between, resume; a coroutine abandoned there
    tr("6. coroutines");
    run(L, "local co = coroutine.create(function() cp_y('EY') return 'done' end) "
           "local ok1 = coroutine.resume(co) cp_main('G') cp_env1('E1') "
           "local ok2, r = coroutine.resume(co) "
           "local co2 = coroutine.create(function() cp_ya('EA') end) local ok3 = coroutine.resume(co2) "
           "rawset(debug.getregistry().W, 2, co2) "
           "return tostring(ok1) .. ' ' .. tostring(ok2) .. ' ' .. tostring(r) .. ' ' .. coroutine.status(co) .. ' ' .. tostring(ok3) "
           ".. ' ' .. coroutine.status(co2)", "  resume");
    lua_State* P = lua_newthread(L); lua_setfield(L, REG, "TP");   // a thread without a C stack: yield is an error there
    st = lua_cpcall(P, f_yield_plain, nullptr); tr("  yield on a thread without a C stack: %d, %s", st, str(P, -1));
    // 7. the engine's callbacks: environment, nested engine cpcall, a Lua error through the engine's frames
    tr("7. engine callbacks");
    run(L, "cp_engine(1, 'EC') cp_main('G') cp_engine(1, 'EC')", "  engine");
    // a C++ exception through lua_cpcall (on a thread of its own: the original leaves that thread's state as the
    // exception found it)
    lua_State* X = lua_newthread(L); lua_setfield(L, REG, "TX");
    int caught = 0;
    try { lua_cpcall(X, f_cxx, nullptr); } catch (int v) { caught = v; }
    tr("  C++ exception through lua_cpcall: caught %d", caught);
    lua_pushnil(L); lua_setfield(L, REG, "TX");
    // 8. churn: environments made and dropped, collector steps inside cpcalls, errors
    tr("8. churn");
    run(L, "local s, n = 0, 0 for i = 1, 3000 do "
           "  if i % 3 == 0 then s = s + cpqG('G') else s = s + cpq1('E1') end n = n + 1 "
           "  if i % 7 == 0 then cp_errE(0) end "
           "  if i % 11 == 0 then s = s + cp_gc() n = n + 1 end "
           "  local t = {} for j = 1, 5 do t[j] = { i, j } end "
           "end return s .. ' ' .. n .. ' calls, ' .. bad() .. ' saw another environment or function'", "  loop");
    // 9. environments of finished calls are not kept: EA (abandoned coroutine), ET (a finished call), EE (failed calls)
    tr("9. released");
    lua_pushcclosure(L, c_cp_env, 0); lua_getfield(L, REG, "ET"); lua_setfenv(L, -2); lua_pushstring(L, "ET"); lua_call(L, 1, 0);
    track_weak(L, "EA", 1); track_weak(L, "ET", 3); track_weak(L, "EE", 4);
    lua_pushnil(L); lua_setfield(L, REG, "EA"); lua_pushnil(L); lua_setfield(L, REG, "ET");
    lua_pushnil(L); lua_setfield(L, GLOB, "cp_ya"); lua_pushnil(L); lua_setfield(L, REG, "EE"); lua_pushnil(L); lua_setfield(L, GLOB, "cp_errE");
    full_gc(L);
    tr("  alive: EA %d, abandoned coroutine %d, ET %d, EE %d", weak_alive(L, 1), weak_alive(L, 2), weak_alive(L, 3), weak_alive(L, 4));
}

static unsigned long long stat(int i) { unsigned long long v[7] = {}; if (radiant_cpcall_stats) radiant_cpcall_stats(0, v, 7); return v[i]; }
enum { S_CALLS, S_REUSED, S_CREATED, S_FALLBACK, S_NESTED, S_DEPTH, S_THREADS };
static int f_empty(lua_State*) { return 0; }

int main(int argc, char** argv) {
    setvbuf(stdout, nullptr, _IONBF, 0);
    g_echo = getenv("CPC_ECHO") != nullptr;
    if (argc < 4) { printf("usage: cpcall_reuse_test.exe <stonehearthd.dll> <lua-5.1.5.dll> <transcript file>\n"); return 2; }
    HMODULE lua = LoadLibraryA(argv[2]);
    if (!lua || !load_api(lua)) { printf("cannot load %s\n", argv[2]); return 2; }
    wchar_t wpath[MAX_PATH]; MultiByteToWideChar(CP_UTF8, 0, argv[1], -1, wpath, MAX_PATH);
    HMODULE eng = LoadLibraryExW(wpath, nullptr, DONT_RESOLVE_DLL_REFERENCES);
    if (!eng) { printf("cannot map %s (%lu)\n", argv[1], GetLastError()); return 2; }
    E = (uint8_t*)eng;
    if (resolve_imports(eng, lua)) { printf("cannot resolve the engine's Lua imports\n"); return 2; }
    for (int i = 0; i < 8; i++) { g_ff[i].vt = g_ffVt; g_ff[i].id = i; memset(g_fud[i].pad, 0, sizeof g_fud[i].pad); g_fud[i].fn = &g_ff[i]; }

    if (!radiant_cpcall_reuse) {                           // the original DLL: write the reference transcript
        lua_State* L = luaL_newstate(); luaL_openlibs(L);
        transcript(L);
        lua_close(L);
        FILE* f = nullptr; fopen_s(&f, argv[3], "wb");
        if (!f) { printf("cannot write %s\n", argv[3]); return 2; }
        fwrite(g_tr.data(), 1, g_tr.size(), f); fclose(f);
        printf("original DLL: transcript written (%zu lines)\n", (size_t)std::count(g_tr.begin(), g_tr.end(), '\n'));
        return 0;
    }
    std::string ref;
    { FILE* f = nullptr; fopen_s(&f, argv[3], "rb"); if (!f) { printf("no reference transcript %s\n", argv[3]); return 2; }
      char b[4096]; size_t n; while ((n = fread(b, 1, sizeof b, f)) > 0) ref.append(b, n); fclose(f); }

    // T: the transcript in every mode = the original's
    for (int mode = 0; mode <= 2; mode++) {
        radiant_cpcall_reuse(mode);
        g_tr.clear();
        lua_State* L = luaL_newstate(); luaL_openlibs(L);
        const unsigned long long c0 = stat(S_CALLS), r0 = stat(S_REUSED);
        transcript(L);
        if (mode == 1) {
            // the C++ exception's closure was released: no longer the engine function, environment = the registry
            lua_getfield(L, REG, "X4");
            const bool released = lua_tocfunction(L, -1) != f_cxx && lua_tocfunction(L, -1) != nullptr;
            lua_getfenv(L, -1);
            CHECK(released && lua_rawequal(L, -1, REG), "M1: the closure of a cpcall left by a C++ exception is idle again");
            lua_settop(L, 0);
        }
        lua_close(L);
        size_t d = 0; while (d < ref.size() && d < g_tr.size() && ref[d] == g_tr[d]) d++;
        size_t ls = ref.rfind('\n', d ? d - 1 : 0); ls = ls == std::string::npos ? 0 : ls + 1;
        CHECK(g_tr == ref, "T: mode %d transcript = the original's (first difference at %zu)\n    original: %.200s\n    mode %d:   %.200s",
              mode, d, ref.c_str() + ls, mode, g_tr.c_str() + (ls < g_tr.size() ? ls : g_tr.size()));
        if (mode == 1) CHECK(stat(S_REUSED) - r0 > 3000, "M1: cached closures used (calls %llu: %llu reused, %llu made, %llu own; %llu threads)",
                             stat(S_CALLS) - c0, stat(S_REUSED) - r0, stat(S_CREATED), stat(S_FALLBACK), stat(S_THREADS));
        if (mode == 2) CHECK(stat(S_CALLS) > c0 && stat(S_REUSED) == r0, "M2: count only (calls %llu, reused +%llu)", stat(S_CALLS) - c0, stat(S_REUSED) - r0);
        if (mode == 0) CHECK(stat(S_CALLS) == c0, "M0: off (no counting)");
    }
    printf("T ok (transcript of %zu bytes, the same in modes 0, 1, 2 as the original DLL's)\n", ref.size());

    // M: mode 1 slot use
    {
        radiant_cpcall_reuse(1);
        lua_State* L = luaL_newstate(); luaL_openlibs(L);
        lua_pushvalue(L, GLOB); lua_setfield(L, REG, "G");
        lua_createtable(L, 0, 0); lua_setfield(L, REG, "ERRT");
        for (int d = 0; d <= 12; d++) { char k[16]; sprintf_s(k, "N%d", d); new_table(L, k); }
        lua_cpcall(L, f_empty, nullptr);                   // the thread's slot table + slot 1
        unsigned long long cr = stat(S_CREATED), ru = stat(S_REUSED), fb = stat(S_FALLBACK), th = stat(S_THREADS);
        for (int i = 0; i < 100; i++) lua_cpcall(L, f_empty, nullptr);
        CHECK(stat(S_CREATED) == cr && stat(S_REUSED) - ru == 100 && stat(S_FALLBACK) == fb, "M: 100 calls on one closure (created +%llu, reused +%llu)",
              stat(S_CREATED) - cr, stat(S_REUSED) - ru);
        for (int i = 0; i < 5; i++) { lua_cpcall(L, f_err, nullptr); lua_settop(L, 0); lua_cpcall(L, f_empty, nullptr); }
        CHECK(stat(S_CREATED) == cr && stat(S_REUSED) - ru == 110, "M: a failed call releases its closure (created +%llu)", stat(S_CREATED) - cr);
        g_tr.clear(); g_nestErr = 0;
        for (int pass = 0; pass < 2; pass++) {
            cr = stat(S_CREATED); ru = stat(S_REUSED); fb = stat(S_FALLBACK);
            lua_pushcclosure(L, c_nest_step, 0); lua_getfield(L, REG, "N12"); lua_setfenv(L, -2); lua_pushnumber(L, 12); lua_call(L, 1, 1); lua_settop(L, 0);
            const unsigned long long dc = stat(S_CREATED) - cr, dr = stat(S_REUSED) - ru, df = stat(S_FALLBACK) - fb;
            CHECK(pass == 0 ? (dc == 7 && dr == 1 && df == 5) : (dc == 0 && dr == 8 && df == 5),
                  "M: 13 nested cpcalls, pass %d: %llu closures made, %llu reused, %llu own (8 per thread)", pass, dc, dr, df);
        }
        lua_State* T = lua_newthread(L);
        lua_cpcall(T, f_empty, nullptr); lua_cpcall(T, f_empty, nullptr);
        CHECK(stat(S_THREADS) == th + 1, "M: a second Lua thread gets its own closures (%llu)", stat(S_THREADS) - th);
        lua_settop(L, 0);
        // bytes per call (collector stopped) and time per call, mode 0 vs 1
        double ns[2], bytes[2];
        const int N = 1000000;
        for (int m = 0; m < 2; m++) {
            radiant_cpcall_reuse(m);
            lua_cpcall(L, f_empty, nullptr);
            lua_gc(L, 0, 0);
            const double b0 = lua_gc(L, 3, 0) * 1024.0 + lua_gc(L, 4, 0);
            for (int i = 0; i < 10000; i++) lua_cpcall(L, f_empty, nullptr);
            bytes[m] = (lua_gc(L, 3, 0) * 1024.0 + lua_gc(L, 4, 0) - b0) / 10000;
            lua_gc(L, 1, 0);
            double best = 1e9;
            for (int rep = 0; rep < 5; rep++) {
                LARGE_INTEGER a, b, f; QueryPerformanceFrequency(&f); QueryPerformanceCounter(&a);
                for (int i = 0; i < N; i++) lua_cpcall(L, f_empty, nullptr);
                QueryPerformanceCounter(&b);
                const double t = (double)(b.QuadPart - a.QuadPart) / f.QuadPart / N * 1e9;
                if (t < best) best = t;
            }
            ns[m] = best;
        }
        printf("timing: lua_cpcall of an empty function: original path %.1f ns + %.0f bytes of garbage, cached closure %.1f ns + %.0f bytes\n",
               ns[0], bytes[0], ns[1], bytes[1]);
        CHECK(bytes[1] == 0 && bytes[0] >= 32, "M: no garbage per call (%.0f vs %.0f bytes)", bytes[1], bytes[0]);
        lua_close(L);
        radiant_cpcall_reuse(0);
    }
    printf("M ok\n");
    printf("%d checks, %d failed\n", g_checks, g_fail);
    return g_fail ? 1 : 0;
}
