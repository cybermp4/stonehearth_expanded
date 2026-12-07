// eq_fast_test.cpp - offline test of eq_fast (hook\src\eq_fast.h) on the REAL engine image and a real Lua DLL.
// The engine (stonehearthd.dll, TDS 0x5C33BC76) is mapped as an image (LoadLibraryEx DONT_RESOLVE_DLL_REFERENCES); its
// lua-5.1.5.dll imports are pointed at the Lua DLL under test, KERNEL32 at the real one, anything else at a stub that
// stops the test. So the stock path is the engine's own code: dispatch_operator 0x10DA030, get_instance_value 0x10DA2C0,
// the Entity / Point3 entry_point + invoke, the holders' get(), the cast graph, the operators. Its static constructors
// never ran: the test sets the registered_class ids it reads and builds luabind-shaped objects (real vtables, real entry
// thunks, real holder vtables; a zeroed cast graph). Paths of the engine that allocate (format_error) are not run.
// The function objects are built as the engine's registration code builds them, read from its instructions in the image
// (not from eq_fast's Spec): vtable and entry from the function_object_impl construction (lea at ctorLea / +11), f from
// the "__eq" memfun_registration (lea at regFLea) - the operator's ILT thunk, not its body (the first build assumed the
// body, as this test did, and in game no == ever took the fast path).
// Two Lua states ("worlds") are built identically; S has the engine's dispatch_operator as __eq, F has eqf::hk_op with
// the engine function as its "trampoline". Every scenario runs the same code in both and compares.
//  A. install: real prologues, the hook asked for at 0x10DA030 with 10 stolen bytes; one changed byte per checked
//     address -> that operator (or all) off (prologues, ILT thunks, the registration's name / f stores, the function
//     object's entry / vtable / f stores, the "__eq" string); the registration stores the thunk, not the operator
//  B. results: Entity (same / other / expired = null pointers, as stock passes them), Point3 (-0.0, NaN, inf, each axis,
//     const holder) - S == F and the engine's known answers; F answers all of them on the fast path; the layout probe
//     (first call) passed
//  C. overrides take the engine path: a Lua __eq in the class table, a changed __index (function / table), an
//     environment without "__eq" (its metatable's), a replaced environment, a function object of the engine's type
//     whose f is another function; a metatable on the instance metatable does not (stock reads __index raw)
//  D. call/return hook: same hook calls in S and F; C-call depth: fast at 198, engine at 199 (stock raises there)
//  E. stack / CallInfo growth: fresh threads with 0..40 values / 0..12 nested C calls before the ==: S and F allocate
//     the same bytes (GC stopped), F falls back exactly where stock grows
//  F. GC timing (fresh worlds): 3000 iterations of == with big strings (GC debt) and finalizable userdata: S and F give
//     the same memory / finalizer trace (stock's 2 GC checks per == kept; some == take the GC-step continuation)
//  G. engine-path shapes with a stand-in engine function: const Entity, no holder, overload chain, 3 arguments,
//     upvalue 2 true, another operator, arg 1 / arg 2 not an instance -> the stand-in answers, counted per reason
//  H. a holder get() that fails (`entity == point`): F runs stock's tail (the class closure) - checked with a stand-in
//     entry function (the engine's error path allocates)
//  I. verify mode: answers = S's, 0 mismatches, every fast answer computed (counted per class); a disagreeing stand-in
//     is counted; lb_census chain called per call; layout probe failed -> every == to the engine
//  J. fallback diagnostic: rows by (reason, class, "__eq" value, function object) with exact counts and fields, RVAs in
//     the output (summary.txt rows, minute log), other threads apart, other operators / a failed layout not counted
//  K. eq_fast=3 (the == whose first GC check is due) and Radiant's GC gate, fresh worlds S / F per case, modes 1 and 3:
//     K1 the probe found the gate byte (+0x29, the byte lua_gc op 8 sets; closed: a due check changes nothing)
//     K2 gate closed + GC due: every == answered fast without a step (mode 1: stock's continuation); S == F answers and
//        GC state (gate / gcstate bytes, GCthreshold, totalbytes, estimate, gcdept)
//     K3 the engine's pattern: gate closed / open windows (debt piles up while closed, every check steps while it is paid
//        back, so stock's second check steps too) with big strings and finalizable userdata: S == F trace of memory,
//        GC state and finalizers every 25 iterations; mode 3 answers after real steps and skips closed-gate checks
//     K4 finalizers that act during the step: toggle a call hook, swap the class closure's function object (lua_setupvalue
//        from C: Lua's debug.setupvalue refuses C closures), recurse 300 deep (stack / CallInfo moved): same answers, hook
//        calls, GC trace; mode 3 falls back to stock's continuation where a check changed
//     K5 a finalizer flipping the operator closure's upvalue 2 from C (stand-in entry returning its argument count):
//        stock's continuation reads it again after the step (one argument + lua_remove) - S == F argument counts;
//        K5b the same with pairs F answers fast: a flip during the step -> stock's continuation (S == F one-argument calls)
//     K6 verify mode: gate closed + due -> the engine's code left the GC counters alone (190 checked, 0 GC mismatches);
//        an "engine" that allocates is counted; gate open + due counted
//     (E also runs with the GC due and the gate closed in mode 3)
//  T. timing: ns per == (Entity, Point3), stock vs fast, loop overhead subtracted; and with the GC due and the gate closed
//     (stock, mode 1, mode 3)
// Usage: eq_fast_test.exe <stonehearthd.dll> <lua-5.1.5.dll>
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <cstdio>
#include <cstdint>
#include <cstring>
#include <cstdarg>
#include <cmath>
#include <string>
#include <vector>

struct lua_State;
static std::vector<std::string> g_log;
static void logf(const char* fmt, ...) { char b[1024]; va_list a; va_start(a, fmt); vsnprintf(b, sizeof b, fmt, a); va_end(a); g_log.push_back(b); }
// install_hook stand-in: the test patches nothing; the engine function itself is the "trampoline" (its code is unchanged)
static uint8_t* g_hookTarget; static size_t g_hookStolen; static void* g_hookDetour; static int g_hookCalls;
static void* install_hook(uint8_t* target, const uint8_t* expect, size_t stolen, void* detour, const char*, void** trampOut = nullptr) {
    g_hookCalls++; g_hookTarget = target; g_hookStolen = stolen; g_hookDetour = detour;
    void* t = memcmp(target, expect, 16) == 0 ? (void*)target : nullptr;
    if (trampOut) *trampOut = t;
    return t;
}
#include "eq_fast.h"

static int g_fail, g_checks;
#define CHECK(c, ...) do { g_checks++; if (!(c)) { g_fail++; printf("  FAIL: "); printf(__VA_ARGS__); printf("\n"); } } while (0)
static bool logged(const char* s) { for (auto& l : g_log) if (l.find(s) != std::string::npos) return true; return false; }
static volatile DWORD g_tid;

// ---- the real Lua API --------------------------------------------------------------------------------------------------
typedef int (*cfn)(lua_State*);
typedef void (*hookfn)(lua_State*, void*);
#define API(name, ret, ...) typedef ret (*name##_t)(__VA_ARGS__); static name##_t name;
API(luaL_newstate, lua_State*) API(luaL_openlibs, void, lua_State*) API(luaL_loadstring, int, lua_State*, const char*)
API(lua_pcall, int, lua_State*, int, int, int) API(lua_call, void, lua_State*, int, int) API(lua_newuserdata, void*, lua_State*, size_t)
API(lua_setmetatable, int, lua_State*, int) API(lua_getmetatable, int, lua_State*, int) API(lua_setfenv, int, lua_State*, int)
API(lua_getfenv, void, lua_State*, int) API(lua_getfield, void, lua_State*, int, const char*) API(lua_setfield, void, lua_State*, int, const char*)
API(lua_pushcclosure, void, lua_State*, cfn, int) API(lua_pushstring, void, lua_State*, const char*) API(lua_pushboolean, void, lua_State*, int)
API(lua_pushnumber, void, lua_State*, double) API(lua_pushnil, void, lua_State*) API(lua_pushlightuserdata, void, lua_State*, void*)
API(lua_createtable, void, lua_State*, int, int) API(lua_rawseti, void, lua_State*, int, int) API(lua_settop, void, lua_State*, int)
API(lua_gettop, int, lua_State*) API(lua_touserdata, void*, lua_State*, int) API(lua_type, int, lua_State*, int)
API(lua_tolstring, const char*, lua_State*, int, size_t*) API(lua_toboolean, int, lua_State*, int) API(lua_tonumber, double, lua_State*, int)
API(lua_pushvalue, void, lua_State*, int) API(lua_close, void, lua_State*) API(lua_gc, int, lua_State*, int, int)
API(lua_sethook, int, lua_State*, hookfn, int, int) API(lua_newthread, lua_State*, lua_State*) API(lua_equal, int, lua_State*, int, int)
API(lua_xmove, void, lua_State*, lua_State*, int) API(lua_getupvalue, const char*, lua_State*, int, int)
API(lua_setupvalue, const char*, lua_State*, int, int)
static bool load_api(HMODULE lua) {
#define G(name) name = (name##_t)GetProcAddress(lua, #name); if (!name) { printf("missing %s\n", #name); return false; }
    G(luaL_newstate) G(luaL_openlibs) G(luaL_loadstring) G(lua_pcall) G(lua_call) G(lua_newuserdata) G(lua_setmetatable)
    G(lua_getmetatable) G(lua_setfenv) G(lua_getfenv) G(lua_getfield) G(lua_setfield) G(lua_pushcclosure) G(lua_pushstring)
    G(lua_pushboolean) G(lua_pushnumber) G(lua_pushnil) G(lua_pushlightuserdata) G(lua_createtable) G(lua_rawseti) G(lua_settop)
    G(lua_gettop) G(lua_touserdata) G(lua_type) G(lua_tolstring) G(lua_toboolean) G(lua_tonumber) G(lua_pushvalue) G(lua_close)
    G(lua_gc) G(lua_sethook) G(lua_newthread) G(lua_equal) G(lua_xmove) G(lua_getupvalue) G(lua_setupvalue)
#undef G
    return true;
}
static const int REG = -10000, GLOB = -10002;

// ---- the engine image --------------------------------------------------------------------------------------------------
static uint8_t* E;
static void unresolved_import() { printf("FATAL: the engine called an import the test does not provide\n"); fflush(stdout); ExitProcess(2); }
static int resolve_imports(HMODULE eng, HMODULE lua, int* luaCount) {
    auto base = (uint8_t*)eng;
    auto nt = (IMAGE_NT_HEADERS64*)(base + ((IMAGE_DOS_HEADER*)base)->e_lfanew);
    auto& dir = nt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_IMPORT];
    HMODULE k32 = GetModuleHandleA("kernel32.dll");
    int missing = 0; *luaCount = 0;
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
            if (src == lua && p) (*luaCount)++;
            DWORD old; VirtualProtect(&iat->u1.Function, 8, PAGE_READWRITE, &old);
            iat->u1.Function = (ULONGLONG)(p ? (void*)p : (void*)unresolved_import);
            VirtualProtect(&iat->u1.Function, 8, old, &old);
        }
    }
    return missing;
}
// registered_class<T>::id globals (dynamic initializers never ran): distinct ids, as luabind gives them
static const uint32_t kIdEntity = 0x2627FB0, kIdWeakEntity = 0x2627FA0, kIdPoint3 = 0x262AAD0, kIdAutoPoint3 = 0x262AEB0;
static void set_class_ids() {
    *(uint64_t*)(E + kIdEntity) = 101; *(uint64_t*)(E + kIdWeakEntity) = 102;
    *(uint64_t*)(E + kIdPoint3) = 201; *(uint64_t*)(E + kIdAutoPoint3) = 202;
}
static const uint32_t kVtEntityHolder = 0x1BC10D0, kVtPoint3Holder = 0x1C253E8, kFunctionTag = 0x39628F8;

// ---- luabind-shaped objects (C++ side) ---------------------------------------------------------------------------------
static uint64_t g_castImpl[16];                            // cast_graph::impl with no vertices: src != target -> (0, -1)
static void* g_castGraph[2] = { g_castImpl, nullptr };
struct FakeCrep { uint8_t raw[0x90]; };
static FakeCrep g_crepEntity, g_crepPoint;
struct FakeFo { uint8_t raw[0x58]; };
static FakeFo g_foEntity, g_foPoint, g_foOverload, g_foOverNext, g_foFake, g_foOtherF, g_foTop;
// the target RVA of a `lea reg, [rip + rel32]` (48 8D modrm rel32) in the image; 0 if the bytes are not one
static uint32_t lea_target(uint32_t at) {
    if (E[at] != 0x48 || E[at + 1] != 0x8D || (E[at + 2] & 0xC7) != 0x05) return 0;
    return (uint32_t)((int64_t)at + 7 + *(const int32_t*)(E + at + 3));
}
// a function object as the engine's code makes it: the "__eq" registration stores f (lea at regFLea), its register_
// constructs the function_object_impl (lea entry at ctorLea, lea vtable at ctorLea + 11, f into +0x48)
static void fo_init(FakeFo& f, int k) {
    const eqf::Spec& s = eqf::kSpec[k];
    memset(f.raw, 0, sizeof f.raw);
    *(uint64_t*)(f.raw + 0x00) = (uint64_t)(E + lea_target(s.ctorLea + 11));
    *(uint64_t*)(f.raw + 0x08) = (uint64_t)(E + lea_target(s.ctorLea));
    *(uint64_t*)(f.raw + 0x20) = 0; *(uint64_t*)(f.raw + 0x28) = 15;   // std::string name: empty (SSO)
    *(uint64_t*)(f.raw + 0x48) = (uint64_t)(E + lea_target(s.regFLea));
}
static int g_fakeExecCalls;                                // another void (*)(lua_State*, Entity&, Entity&): pushes true
static void fake_exec(lua_State* L, void*, void*) { g_fakeExecCalls++; lua_pushboolean(L, 1); }
static void abort_vcall() { printf("FATAL: a control block's virtual function was called\n"); ExitProcess(2); }
static void* g_cbVtbl[4] = { (void*)abort_vcall, (void*)abort_vcall, (void*)abort_vcall, (void*)abort_vcall };
struct CtrlBlock { void** vt; volatile long uses, weaks; };
struct FakeEntity { uint64_t pad[8]; };
static FakeEntity g_ents[8];
static CtrlBlock g_cbs[8];                                 // 0 and 7: expired (uses 0)
static double g_lastPoint[3];

// ---- worlds ------------------------------------------------------------------------------------------------------------
struct World { lua_State* L; bool fast; };
static World S, F;
static uint8_t* new_instance(lua_State* L, FakeCrep& crep, const char* clsKey) {
    uint8_t* rep = (uint8_t*)lua_newuserdata(L, 0x40);
    memset(rep, 0, 0x40);
    *(void**)(rep + 0x28) = &crep;
    lua_getfield(L, REG, "eqt_mt"); lua_setmetatable(L, -2);
    lua_getfield(L, REG, clsKey); lua_setfenv(L, -2);
    return rep;
}
static int l_ent(lua_State* L) {                           // ent(n [, const [, class key]])
    const int n = (int)lua_tonumber(L, 1);
    const int cst = lua_toboolean(L, 2);
    const char* cls = lua_type(L, 3) == 4 ? lua_tolstring(L, 3, nullptr) : "eqt_cls_Entity";
    uint8_t* rep = new_instance(L, g_crepEntity, cls);
    uint8_t* h = (uint8_t*)calloc(1, 0x38);
    *(uint64_t*)h = (uint64_t)(E + kVtEntityHolder);
    h[8] = (uint8_t)cst;
    *(void**)(h + 0x10) = &g_ents[n & 7]; *(void**)(h + 0x18) = &g_cbs[n & 7];
    *(void**)rep = h;
    return 1;
}
static int l_pt(lua_State* L) {                            // pt(x, y, z [, const])
    const int cst = lua_toboolean(L, 4);                   // (before the new userdata lands at index 4)
    uint8_t* rep = new_instance(L, g_crepPoint, "eqt_cls_Point3");
    uint8_t* h = (uint8_t*)calloc(1, 0x30);
    double* v = (double*)calloc(3, sizeof(double));
    for (int i = 0; i < 3; i++) v[i] = lua_tonumber(L, i + 1);
    memcpy(g_lastPoint, v, sizeof g_lastPoint);
    *(uint64_t*)h = (uint64_t)(E + kVtPoint3Holder);
    h[8] = (uint8_t)cst;
    *(void**)(h + 0x10) = v;
    *(void**)rep = h;
    return 1;
}
static int l_noholder(lua_State* L) { new_instance(L, g_crepEntity, "eqt_cls_Entity"); return 1; }
static int l_envof(lua_State* L) { lua_getfenv(L, 1); return 1; }
static int l_setenv(lua_State* L) { lua_settop(L, 2); lua_setfenv(L, 1); return 0; }
static int l_bits_differ(lua_State* L) {                   // the two points' doubles differ bitwise
    const double* a = *(double**)(*(uint8_t**)lua_touserdata(L, 1) + 0x10);
    const double* b = *(double**)(*(uint8_t**)lua_touserdata(L, 2) + 0x10);
    lua_pushboolean(L, memcmp(a, b, 24) != 0); return 1;
}
static int l_qpc(lua_State* L) {
    LARGE_INTEGER c, f; QueryPerformanceCounter(&c); QueryPerformanceFrequency(&f);
    lua_pushnumber(L, (double)c.QuadPart / (double)f.QuadPart); return 1;
}
static int l_nccalls(lua_State* L) { lua_pushnumber(L, *(uint16_t*)((uint8_t*)L + eqf::kLnCcalls)); return 1; }
// finalizable objects with one shared metatable (newproxy(true) would key a weak table by metatable addresses: the GC's
// work would then depend on where the allocator put things, and two identical stock worlds would already differ)
static int l_finmt(lua_State* L) { lua_createtable(L, 0, 1); lua_pushvalue(L, -1); lua_setfield(L, REG, "eqt_finmt"); return 1; }
static int l_finobj(lua_State* L) { lua_newuserdata(L, 8); lua_getfield(L, REG, "eqt_finmt"); lua_setmetatable(L, -2); return 1; }
static int l_eqop(lua_State* L) { lua_getfield(L, REG, "eqt_mt"); lua_getfield(L, -1, "__eq"); return 1; }   // the instance metatable's __eq
static int l_deep(lua_State* L) {                          // deep(n, a, b): n nested C calls, then lua_equal(a, b)
    const int n = (int)lua_tonumber(L, 1);
    if (n > 0) {
        lua_pushcclosure(L, l_deep, 0); lua_pushnumber(L, n - 1); lua_pushvalue(L, 2); lua_pushvalue(L, 3);
        lua_call(L, 3, 2);
        return 2;
    }
    lua_pushnumber(L, *(uint16_t*)((uint8_t*)L + eqf::kLnCcalls) + 1);   // depth inside the operator (callTMres' luaD_call)
    lua_pushboolean(L, lua_equal(L, 2, 3));
    return 2;
}
static int l_nest(lua_State* L) {                          // nest(n, a, b): n nested C calls (CallInfos), then __eq(a, b) called
    const int n = (int)lua_tonumber(L, 1);
    lua_pushcclosure(L, n > 0 ? l_nest : l_eqop, 0);
    if (n > 0) { lua_pushnumber(L, n - 1); lua_pushvalue(L, 2); lua_pushvalue(L, 3); lua_call(L, 3, 1); return 1; }
    lua_call(L, 0, 1);
    lua_pushvalue(L, 2); lua_pushvalue(L, 3);
    lua_call(L, 2, 1);
    return 1;
}
// stand-in "engine" functions for the shapes whose engine path would allocate (format_error) or raise
static int g_fakeOpCalls, g_fakeOpTop;
static int fake_op(lua_State* L) { g_fakeOpCalls++; g_fakeOpTop = lua_gettop(L); lua_pushstring(L, "engine"); return 1; }
static int fake_true(lua_State* L) { (void)L; lua_pushboolean(L, 1); return 1; }
static int g_fakeEntryCalls, g_fakeEntryTop;
static int fake_entry(lua_State* L) { g_fakeEntryCalls++; g_fakeEntryTop = lua_gettop(L); lua_pushstring(L, "engine entry"); return 1; }
static int fake_entry_top(lua_State* L) { lua_pushnumber(L, lua_gettop(L)); return 1; }   // its argument count (no allocation)
// K: the GC gate (lua_gc op 8), the collector's state as a string, a function object userdata of another f
static int l_gate(lua_State* L) { lua_gc(L, 8, (int)lua_tonumber(L, 1)); return 0; }
static int l_gcsig(lua_State* L) {
    const uint8_t* g = *(const uint8_t* const*)((const uint8_t*)L + eqf::kLG);
    const int t = eqf::g_offTotal;
    char b[160];
    sprintf_s(b, "%02X%02X/%llu/%llu/%llu/%llu", g[0x29], g[0x2A], (unsigned long long)*(const uint64_t*)(g + eqf::g_offThresh),
              (unsigned long long)*(const uint64_t*)(g + t), (unsigned long long)*(const uint64_t*)(g + t + 8),
              (unsigned long long)*(const uint64_t*)(g + t + 16));
    lua_pushstring(L, b); return 1;
}
static int l_fo_other(lua_State* L) { *(FakeFo**)lua_newuserdata(L, 8) = &g_foOtherF; return 1; }
static int l_gcrestart(lua_State* L) { lua_gc(L, 1, 0); return 0; }       // GCthreshold = totalbytes: the next GC check is due
// a C closure's upvalue read / changed by C code (Lua's debug.getupvalue / setupvalue refuse C functions)
static int l_cgetup(lua_State* L) { lua_settop(L, 2); return lua_getupvalue(L, 1, (int)lua_tonumber(L, 2)) ? 1 : 0; }
static int l_csetup(lua_State* L) { lua_settop(L, 3); lua_pushvalue(L, 3); lua_setupvalue(L, 1, (int)lua_tonumber(L, 2)); return 0; }
static int fake_alloc_op(lua_State* L) {                   // "the engine" allocating before it answers (verify's GC check)
    lua_createtable(L, 4, 4); lua_settop(L, -2);
    return ((cfn)(E + eqf::kRvaOp))(L);
}

static void push_entry_closure(lua_State* L, FakeFo* fo, cfn f) {
    *(FakeFo**)lua_newuserdata(L, 8) = fo;
    lua_pushlightuserdata(L, E + kFunctionTag);
    lua_pushcclosure(L, f, 2);
}
static void build_world(World& w, bool fast) {
    w.fast = fast;
    lua_State* L = w.L = luaL_newstate();
    luaL_openlibs(L);
    lua_createtable(L, 0, 4);                              // the instance metatable, as luabind makes it
    lua_pushcclosure(L, (cfn)(E + eqf::kRvaGiv), 0); lua_rawseti(L, -2, 1);
    lua_pushcclosure(L, (cfn)(E + eqf::kRvaGiv), 0); lua_setfield(L, -2, "__index");
    lua_pushstring(L, "__eq"); lua_pushboolean(L, 0);
    lua_pushcclosure(L, fast ? (cfn)eqf::hk_op : (cfn)(E + eqf::kRvaOp), 2); lua_setfield(L, -2, "__eq");
    lua_setfield(L, REG, "eqt_mt");
    struct C { const char* key; FakeFo* fo; cfn f; } cls[6] = {
        { "eqt_cls_Entity", &g_foEntity, (cfn)(E + eqf::kSpec[0].entryThunk) }, { "eqt_cls_Point3", &g_foPoint, (cfn)(E + eqf::kSpec[1].entryThunk) },
        { "eqt_cls_EntOver", &g_foOverload, (cfn)(E + eqf::kSpec[0].entryThunk) }, { "eqt_cls_EntFake", &g_foFake, fake_entry },
        { "eqt_cls_EntOtherF", &g_foOtherF, (cfn)(E + eqf::kSpec[0].entryThunk) }, { "eqt_cls_EntTop", &g_foTop, fake_entry_top } };
    for (auto& c : cls) {
        lua_createtable(L, 0, 2);
        push_entry_closure(L, c.fo, c.f); lua_setfield(L, -2, "__eq");
        lua_pushstring(L, c.key); lua_setfield(L, -2, "name");
        lua_setfield(L, REG, c.key);
    }
    const struct { const char* n; cfn f; } fns[] = { { "ent", l_ent }, { "pt", l_pt }, { "noholder", l_noholder }, { "envof", l_envof },
        { "setenv", l_setenv }, { "bits_differ", l_bits_differ }, { "qpc", l_qpc }, { "nccalls", l_nccalls }, { "eqop", l_eqop },
        { "finmt", l_finmt }, { "finobj", l_finobj }, { "gate", l_gate }, { "gcsig", l_gcsig }, { "fo_other", l_fo_other }, { "gcrestart", l_gcrestart },
        { "cgetup", l_cgetup }, { "csetup", l_csetup } };
    for (auto& f : fns) { lua_pushcclosure(L, f.f, 0); lua_setfield(L, GLOB, f.n); }
    // direct-call shapes: other upvalues / operator names (what luabind makes for __unm / __lt)
    lua_pushstring(L, "__eq"); lua_pushboolean(L, 1); lua_pushcclosure(L, fast ? (cfn)eqf::hk_op : fake_op, 2); lua_setfield(L, GLOB, "op_eq_unary");
    lua_pushstring(L, "__lt"); lua_pushboolean(L, 0); lua_pushcclosure(L, fast ? (cfn)eqf::hk_op : fake_op, 2); lua_setfield(L, GLOB, "op_lt");
}
static std::string run(World& w, const char* code) {       // runs a chunk, returns its result as a string ("ERR: ..." on error)
    lua_State* L = w.L;
    const int top = lua_gettop(L);
    std::string r;
    if (luaL_loadstring(L, code) != 0 || lua_pcall(L, 0, 1, 0) != 0) r = std::string("ERR: ") + (lua_tolstring(L, -1, nullptr) ? lua_tolstring(L, -1, nullptr) : "?");
    else { const char* s = lua_tolstring(L, -1, nullptr); r = s ? s : (lua_type(L, -1) == 1 ? (lua_toboolean(L, -1) ? "true" : "false") : "nil"); }
    lua_settop(L, top);
    return r;
}
static uint64_t mem(lua_State* L) { return ((uint64_t)lua_gc(L, 3, 0) << 10) + (uint64_t)lua_gc(L, 4, 0); }
static eqf::Stats& st() { return eqf::g_srv; }
static void reset_stats() { eqf::g_srv = eqf::Stats(); eqf::g_oth = eqf::Stats(); }
static uint64_t fast_total() { return st().fast[0] + st().fast[1]; }
static uint64_t answered() { return fast_total() + st().gcstep; }   // fast, or stock's continuation after a GC step
static uint64_t fb_total() { uint64_t t = 0; for (int i = 1; i < eqf::FB_COUNT; i++) t += st().fb[i]; return t; }
static int g_hookCount;
static void count_hook(lua_State*, void*) { g_hookCount++; }
static int g_censusCalls;
static void census_stub(lua_State*) { g_censusCalls++; }
// two traces must be equal (and not an error): the first difference is printed
static void check_same(const char* what, const std::string& a, const std::string& b) {
    size_t dpos = 0;
    while (dpos < a.size() && dpos < b.size() && a[dpos] == b[dpos]) dpos++;
    const size_t dfrom = dpos > 60 ? dpos - 60 : 0;
    CHECK(a.find("ERR") == std::string::npos && !a.empty() && a == b, "%s: S == F (first difference at %zu of %zu / %zu)\n    S ...%.220s\n    F ...%.220s",
          what, dpos, a.size(), b.size(), a.c_str() + dfrom, b.c_str() + dfrom);
}
// the finalizer count of a trace's last row "i:memory:fin:..."
static int last_fin(const std::string& a) {
    const size_t c = a.rfind(','), row = c == std::string::npos ? 0 : c + 1;
    int i = 0, fin = -1; double m = 0;
    return sscanf_s(a.c_str() + row, "%d:%lf:%d", &i, &m, &fin) == 3 ? fin : -1;
}
// fresh worlds S / F (the GC's work depends on the whole heap, so traces are compared from identical starts)
static void fresh_worlds() {
    lua_close(S.L); lua_close(F.L);
    build_world(S, false); build_world(F, true);
    lua_pushcclosure(F.L, l_deep, 0); lua_setfield(F.L, GLOB, "deep");
    lua_pushcclosure(S.L, l_deep, 0); lua_setfield(S.L, GLOB, "deep");
}

static const char* kMain =
    "local z0 = 0 local nz, nan, inf = -z0, z0 / z0, math.huge "
    "local E1, E1b, E2, X0, X7 = ent(1), ent(1), ent(2), ent(0), ent(7) "
    "local P = { pt(1,2,3), pt(1,2,3), pt(1,2,4), pt(0,0,0), pt(nz,0,nz), pt(nan,1,1), pt(nan,1,1), pt(inf,1,1), pt(inf,1,1), "
    "            pt(-inf,1,1), pt(2,2,3), pt(1,3,3), pt(1,2,3,true), pt(nz,nz,nz) } "
    "local out = {} local function add(v) out[#out + 1] = tostring(v) end "
    "add(E1 == E1b) add(E1 == E2) add(E1 ~= E2) add(E1 == X0) add(X0 == X7) add(X0 == E1) add(E2 == E1) add(E1 ~= E1b) "
    "for i = 1, #P do for j = 1, #P do add(P[i] == P[j]) end end "
    "add(bits_differ(P[4], P[5])) add(bits_differ(P[4], P[14])) "
    "return table.concat(out, ',')";

int main(int argc, char** argv) {
    setvbuf(stdout, nullptr, _IONBF, 0);
    if (argc < 3) { printf("usage: eq_fast_test.exe <stonehearthd.dll> <lua-5.1.5.dll>\n"); return 2; }
    HMODULE lua = LoadLibraryA(argv[2]);
    if (!lua || !load_api(lua)) { printf("cannot load %s\n", argv[2]); return 2; }
    wchar_t wpath[MAX_PATH]; MultiByteToWideChar(CP_UTF8, 0, argv[1], -1, wpath, MAX_PATH);
    HMODULE eng = LoadLibraryExW(wpath, nullptr, DONT_RESOLVE_DLL_REFERENCES);
    if (!eng) { printf("cannot map %s (%lu)\n", argv[1], GetLastError()); return 2; }
    E = (uint8_t*)eng;
    g_tid = GetCurrentThreadId();

    // A: install on the real image
    {
        eqf::install(eng, lua, 0, &g_tid);
        CHECK(g_hookCalls == 0 && !eqf::g_mode, "A: eq_fast=0 installs nothing");
        // the registration code, read independently of install: f = the operator's ILT thunk (not its body), entry, vtable
        for (int k = 0; k < eqf::kSpecCount; k++) {
            const eqf::Spec& s = eqf::kSpec[k];
            const uint32_t f = lea_target(s.regFLea), t = s.execThunk;
            CHECK(f == t && f != s.exec && E[t] == 0xE9 && (uint32_t)((int64_t)t + 5 + *(const int32_t*)(E + t + 1)) == s.exec,
                  "A: %s registration stores f = 0x%X, the ILT thunk of the operator 0x%X", s.name, f, s.exec);
            CHECK(lea_target(s.regFLea - 11) == eqf::kRvaEqName && !memcmp(E + eqf::kRvaEqName, "__eq", 5), "A: %s registration name \"__eq\"", s.name);
            CHECK(lea_target(s.ctorLea) == s.entryThunk && lea_target(s.ctorLea + 11) == s.vtable && E[s.ctorLea + 0x3B + 3] == 0x48,
                  "A: %s function object: entry 0x%X, vtable 0x%X, f stored at +0x48", s.name, lea_target(s.ctorLea), lea_target(s.ctorLea + 11));
        }
        const uint32_t probes[] = { eqf::kRvaGiv + 3, eqf::kSpec[0].entryFn + 2, eqf::kSpec[1].invokeFn + 5, eqf::kSpec[0].exec + 1,
                                    eqf::kSpec[1].exec + 9, eqf::kSpec[1].entryThunk + 1, eqf::kRvaOp + 4,
                                    eqf::kSpec[0].execThunk + 1, eqf::kSpec[1].regFLea + 3, eqf::kSpec[0].regFLea - 4 + 3,
                                    eqf::kSpec[0].ctorLea + 3, eqf::kSpec[1].ctorLea + 11 + 3, eqf::kSpec[1].ctorLea + 0x3B + 3,
                                    eqf::kRvaEqName + 2 };
        const int kProbes = (int)(sizeof probes / sizeof probes[0]);
        const char* expect[] = { "get_instance_value 0x10DA2C0: engine bytes differ", "Entity NOT applied", "Point3 NOT applied",
                                 "Entity NOT applied", "Point3 NOT applied", "Point3 NOT applied", "hook failed",
                                 "Entity NOT applied", "Point3 NOT applied", "Entity NOT applied",
                                 "Entity NOT applied", "Point3 NOT applied", "Point3 NOT applied",
                                 "NOT applied (no operator matched)" };
        for (int i = 0; i < kProbes; i++) {
            g_log.clear(); g_hookCalls = 0; eqf::g_mode = 0; eqf::g_opOrig = nullptr;
            for (int k = 0; k < eqf::kSpecCount; k++) eqf::g_entry[k] = nullptr;
            uint8_t* p = E + probes[i]; DWORD old;
            if (!VirtualProtect(p, 1, PAGE_EXECUTE_READWRITE, &old)) { CHECK(false, "A%d: cannot change the byte at 0x%X", i, probes[i]); continue; }
            *p ^= 0x01; VirtualProtect(p, 1, old, &old);
            eqf::install(eng, lua, 1, &g_tid);
            CHECK(logged(expect[i]), "A%d: '%s' logged", i, expect[i]);
            const bool allOff = i == 0 || i == 6 || i == kProbes - 1;
            CHECK(allOff ? !eqf::g_mode : (eqf::g_mode == 1 && g_hookCalls == 1), "A%d: %s", i, allOff ? "nothing on" : "the other operator still goes");
            VirtualProtect(p, 1, PAGE_EXECUTE_READWRITE, &old); *p ^= 0x01; VirtualProtect(p, 1, old, &old);
        }
        g_log.clear(); g_hookCalls = 0; eqf::g_mode = 0; eqf::g_opOrig = nullptr;
        eqf::install(eng, lua, 1, &g_tid);
        CHECK(g_hookCalls == 1 && g_hookTarget == E + eqf::kRvaOp && g_hookStolen == 10 && g_hookDetour == (void*)eqf::hk_op,
              "A: hook asked for at 0x10DA030, 10 stolen bytes");
        CHECK(E[eqf::kRvaOp + 10] == 0x48 && E[eqf::kRvaOp + 11] == 0x89, "A: the stolen bytes end on an instruction start");
        CHECK(eqf::g_opOrig == (eqf::cfn_t)(E + eqf::kRvaOp) && eqf::g_mode == 1 && eqf::g_entry[0] && eqf::g_entry[1], "A: both operators on");
        CHECK(logged("eq_fast (luabind == / ~= on engine classes without the class-table call and overload scoring; exact): ON (Entity, Point3)"),
              "A: ON log (%s)", g_log.empty() ? "" : g_log.back().c_str());
        CHECK(*(const uint64_t*)(E + eqf::kSpec[0].vtable + 8) == (uint64_t)(E + eqf::kSpec[0].callThunk), "A: vtable slot 1 relocated");
    }
    printf("A ok\n");

    int luaImports = 0;
    const int missing = resolve_imports(eng, lua, &luaImports);
    if (missing) { printf("cannot resolve %d engine imports\n", missing); return 2; }
    set_class_ids();
    for (int i = 0; i < 8; i++) { g_cbs[i].vt = g_cbVtbl; g_cbs[i].uses = (i == 0 || i == 7) ? 0 : 1; g_cbs[i].weaks = 1; }
    memset(g_crepEntity.raw, 0, sizeof g_crepEntity.raw); memset(g_crepPoint.raw, 0, sizeof g_crepPoint.raw);
    *(const char**)(g_crepEntity.raw + 0x20) = "Entity"; *(const char**)(g_crepPoint.raw + 0x20) = "Point3";
    *(void**)(g_crepEntity.raw + eqf::kCrepCasts) = g_castGraph; *(void**)(g_crepPoint.raw + eqf::kCrepCasts) = g_castGraph;
    fo_init(g_foEntity, 0); fo_init(g_foPoint, 1); fo_init(g_foOverload, 0); fo_init(g_foOverNext, 0); fo_init(g_foFake, 0);
    fo_init(g_foOtherF, 0);
    *(void**)(g_foOverload.raw + eqf::kFoNext) = &g_foOverNext;
    *(uint64_t*)(g_foFake.raw + eqf::kFoEntry) = (uint64_t)fake_entry;
    *(uint64_t*)(g_foOtherF.raw + eqf::kFoF) = (uint64_t)fake_exec;   // the engine's type and entry, another function as f
    fo_init(g_foTop, 0); *(uint64_t*)(g_foTop.raw + eqf::kFoEntry) = (uint64_t)fake_entry_top;
    build_world(S, false);
    build_world(F, true);
    printf("engine image: %d lua-5.1.5.dll imports resolved\n", luaImports);

    // B: results
    {
        reset_stats();
        const std::string rs = run(S, kMain), rf = run(F, kMain);
        CHECK(rs.find("ERR") == std::string::npos && rs == rf, "B: S == F\n    S %s\n    F %s", rs.c_str(), rf.c_str());
        // the engine's answers (the first 8 Entity rows; then 14 x 14 points; then the two bit checks)
        std::vector<std::string> v; size_t p0 = 0;
        for (size_t p; (p = rs.find(',', p0)) != std::string::npos; p0 = p + 1) v.push_back(rs.substr(p0, p - p0));
        v.push_back(rs.substr(p0));
        CHECK(v.size() == 8 + 196 + 2, "B: %zu answers", v.size());
        if (v.size() == 206) {
            const char* ent[8] = { "true", "false", "true", "false", "true", "false", "false", "false" };
            for (int i = 0; i < 8; i++) CHECK(v[i] == ent[i], "B: Entity answer %d = %s (engine %s)", i, v[i].c_str(), ent[i]);
            auto pq = [&](int i, int j) { return v[8 + (i - 1) * 14 + (j - 1)]; };
            CHECK(pq(1, 2) == "true" && pq(1, 3) == "false" && pq(1, 11) == "false" && pq(1, 12) == "false", "B: Point3 equal / x / y / z");
            CHECK(pq(4, 5) == "true" && pq(4, 14) == "true" && pq(5, 14) == "true", "B: Point3 -0.0 == 0.0 (ucomisd)");
            CHECK(pq(6, 7) == "false" && pq(6, 6) == "true", "B: Point3 NaN never equal (the same object: raw-equal, no metamethod)");
            CHECK(pq(8, 9) == "true" && pq(8, 10) == "false", "B: Point3 inf");
            CHECK(pq(1, 13) == "true" && pq(13, 2) == "true", "B: Point3 const holder matches T const&");
            CHECK(v[204] == "true" && v[205] == "true", "B: the -0.0 points really differ bitwise from 0.0");
        }
        CHECK(answered() == 190 && fb_total() == 0, "B: F answered all on the fast path (Entity %llu, Point3 %llu, after a GC step %llu, engine %llu)",
              (unsigned long long)st().fast[0], (unsigned long long)st().fast[1], (unsigned long long)st().gcstep, (unsigned long long)fb_total());
        CHECK(logged("eq_fast: Lua layout checked ("), "B: the layout probe passed (%s)", g_log.empty() ? "" : g_log.back().c_str());
        CHECK(logged("; GC gate byte +0x29)"), "B: the layout probe found the GC gate byte (%s)", g_log.empty() ? "" : g_log.back().c_str());
    }
    printf("B ok\n");

    // C: overrides -> the engine path, same answers
    {
        const char* cases[] = {
            "local E1, E2 = ent(1), ent(2) local C = envof(E1) local orig = rawget(C, '__eq') local n = 0 "
            "rawset(C, '__eq', function(a, b) n = n + 1 return 'lua' end) local r = tostring(E1 == E2) .. n "
            "rawset(C, '__eq', orig) return r .. tostring(E1 == E2)",
            "local E1, E1b = ent(1), ent(1) local M = getmetatable(E1) local gi = rawget(M, '__index') "
            "rawset(M, '__index', function(t, k) if k == '__eq' then return function() return false end end return gi(t, k) end) "
            "local r = tostring(E1 == E1b) rawset(M, '__index', gi) return r .. tostring(E1 == E1b)",
            "local E1, E1b = ent(1), ent(1) local M = getmetatable(E1) local gi = rawget(M, '__index') "
            "rawset(M, '__index', { __eq = rawget(envof(E1), '__eq') }) local r = tostring(E1 == E1b) rawset(M, '__index', gi) "
            "return r .. tostring(E1 == E1b)",
            "local E1, E1b = ent(1), ent(1) local C = envof(E1) local C2 = setmetatable({}, { __eq = rawget(C, '__eq') }) "
            "setenv(E1, C2) local r = tostring(E1 == E1b) setenv(E1, C) return r",
            "local E1, E2 = ent(1), ent(2) local C = envof(E1) setenv(E1, { __eq = function() return 1 end }) "
            "local r = tostring(E1 == E2) setenv(E1, C) return r .. tostring(E1 == E2)",
            // the instance metatable's own metatable: not looked at by stock (its __index is read raw) - fast
            "local E1, E1b = ent(1), ent(1) local M = getmetatable(E1) setmetatable(M, { __index = function() return 1 end }) "
            "local r = tostring(E1 == E1b) setmetatable(M, nil) return r",
            // a function object of the engine's type and entry whose f is another function: the engine's invoke calls it
            // (it answers true for two different entities), the fast path must not call the engine's operator instead
            "local A, B = ent(1, false, 'eqt_cls_EntOtherF'), ent(2) return tostring(A == B)",
        };
        const char* expect[] = { "true1false", "falsetrue", "truetrue", "true", "truefalse", "true", "true" };
        const int why[] = { eqf::FB_NOT_ENGINE, eqf::FB_INDEX, eqf::FB_INDEX, eqf::FB_NO_EQ, eqf::FB_NOT_ENGINE, eqf::FB_NONE, eqf::FB_NOT_ENGINE };
        const int fastAfter[] = { 1, 1, 1, 0, 1, 1, 0 };
        for (int i = 0; i < 7; i++) {
            reset_stats(); g_fakeExecCalls = 0;
            const std::string rs = run(S, cases[i]), rf = run(F, cases[i]);
            CHECK(i != 6 || g_fakeExecCalls == 2, "C%d: the other f ran in S and F (%d)", i, g_fakeExecCalls);
            CHECK(rs == expect[i] && rf == rs, "C%d: S %s, F %s (expected %s)", i, rs.c_str(), rf.c_str(), expect[i]);
            CHECK((why[i] == eqf::FB_NONE ? fb_total() == 0 : st().fb[why[i]] == 1 && fb_total() == 1) && answered() == (uint64_t)fastAfter[i],
                  "C%d: engine path %s (%s %llu of %llu), fast %llu", i, why[i] == eqf::FB_NONE ? "never" : "once", eqf::kFbName[why[i]],
                  (unsigned long long)st().fb[why[i]], (unsigned long long)fb_total(), (unsigned long long)answered());
        }
    }
    printf("C ok\n");

    // D: hooks and C-call depth
    {
        const char* code = "local A, B, P, Q = ent(1), ent(2), pt(1,2,3), pt(1,2,3) local n = 0 "
                           "for i = 1, 10 do if A == B then n = n + 1 end if P == Q then n = n + 10 end end return n";
        int counts[2];
        for (int w = 0; w < 2; w++) {
            World& x = w ? F : S;
            reset_stats(); g_hookCount = 0;
            lua_sethook(x.L, count_hook, 1 | 2, 0);
            const std::string r = run(x, code);
            lua_sethook(x.L, nullptr, 0, 0);
            counts[w] = g_hookCount;
            CHECK(r == "100", "D: hooked run answers (%s)", r.c_str());
        }
        CHECK(counts[0] == counts[1] && counts[0] > 40, "D: call/return hook calls S %d == F %d", counts[0], counts[1]);
        CHECK(st().fb[eqf::FB_HOOK] == 20 && fast_total() == 0, "D: hooked == took the engine path (%llu)", (unsigned long long)st().fb[eqf::FB_HOOK]);

        // depth: find n with depth 198 inside the operator
        lua_pushcclosure(F.L, l_deep, 0); lua_setfield(F.L, GLOB, "deep");
        lua_pushcclosure(S.L, l_deep, 0); lua_setfield(S.L, GLOB, "deep");
        const std::string d0 = run(F, "local d, r = deep(0, ent(1), ent(1)) return d");
        const int base = atoi(d0.c_str());
        CHECK(base >= 1 && base < 20, "D: depth probe (%s)", d0.c_str());
        char code198[160], code199[160];
        sprintf_s(code198, "local d, r = deep(%d, ent(1), ent(1)) return d .. ':' .. tostring(r)", 198 - base);
        sprintf_s(code199, "local d, r = deep(%d, ent(1), ent(2)) return d .. ':' .. tostring(r)", 199 - base);
        reset_stats();
        const std::string a = run(S, code198), b = run(F, code198);
        CHECK(a == "198:true" && b == a && answered() == 1, "D: depth 198: S %s, F %s, fast %llu", a.c_str(), b.c_str(), (unsigned long long)answered());
        reset_stats(); g_fakeOpCalls = 0;
        eqf::g_opOrig = fake_op;                           // stock raises "C stack overflow" here (through engine frames): stand-in
        const std::string c = run(F, code199);
        eqf::g_opOrig = (eqf::cfn_t)(E + eqf::kRvaOp);
        CHECK(c == "199:true" && g_fakeOpCalls == 1 && st().fb[eqf::FB_DEPTH] == 1, "D: depth 199 -> engine path (%s, stand-in %d)", c.c_str(), g_fakeOpCalls);
    }
    printf("D ok\n");

    // E: stack / CallInfo growth. gcv 0: GC stopped, mode 1; gcv 1: mode 3 with the GC due and its gate closed (every GC
    // check does nothing) - either way the byte counts are allocations only
    for (int gcv = 0; gcv < 2; gcv++) {
        eqf::g_mode = gcv ? 3 : 1;
        auto gc_off = [&](lua_State* L) { if (gcv) { lua_gc(L, 8, 1); lua_gc(L, 1, 0); } else lua_gc(L, 0, 0); };
        auto gc_on = [&](lua_State* L) { if (gcv) lua_gc(L, 8, 0); lua_gc(L, 1, 0); };
        const char* tag = gcv ? "E (gate closed, GC due, mode 3)" : "E";
        int fbStack = 0, fastN = 0, dueN = 0;
        for (int fill = 0; fill <= 30; fill++) {
            uint64_t d[2]; int res[2];
            for (int w = 0; w < 2; w++) {
                lua_State* L = (w ? F : S).L;
                gc_off(L);
                const int top = lua_gettop(L);
                lua_State* T = lua_newthread(L);
                for (int i = 0; i < fill; i++) lua_pushnil(T);
                l_eqop(T);                                 // [.., mt, __eq] (fill + 4 values: within the new thread's 39 free slots)
                lua_pushcclosure(T, l_ent, 0); lua_pushnumber(T, 1); lua_call(T, 1, 1);
                lua_pushcclosure(T, l_ent, 0); lua_pushnumber(T, 1); lua_call(T, 1, 1);
                reset_stats();
                const uint64_t m0 = mem(L);
                lua_call(T, 2, 1);
                d[w] = mem(L) - m0; res[w] = lua_toboolean(T, -1);
                if (w) { fbStack += (int)st().fb[eqf::FB_STACK]; fastN += (int)answered(); dueN += (int)st().dueClosed; }
                lua_settop(L, top);
                gc_on(L);
            }
            CHECK(d[0] == d[1] && res[0] == 1 && res[1] == 1, "%s: stack fill %d: S allocates %llu, F %llu", tag, fill, (unsigned long long)d[0], (unsigned long long)d[1]);
        }
        CHECK(fbStack >= 1 && fbStack + fastN == 31, "%s: stack growth cases took the engine path (%d), the rest fast (%d)", tag, fbStack, fastN);
        CHECK(gcv ? dueN == fastN : dueN == 0, "%s: GC due with the gate closed at %d of the fast ones", tag, dueN);
        int fbCi = 0;
        for (int nest = 0; nest <= 12; nest++) {
            uint64_t d[2]; int res[2];
            for (int w = 0; w < 2; w++) {
                lua_State* L = (w ? F : S).L;
                gc_off(L);
                const int top = lua_gettop(L);
                lua_State* T = lua_newthread(L);
                lua_pushcclosure(T, l_nest, 0); lua_pushnumber(T, nest);
                lua_pushcclosure(T, l_ent, 0); lua_pushnumber(T, 1); lua_call(T, 1, 1);
                lua_pushcclosure(T, l_ent, 0); lua_pushnumber(T, 2); lua_call(T, 1, 1);
                reset_stats();
                const uint64_t m0 = mem(L);
                lua_call(T, 3, 1);
                d[w] = mem(L) - m0; res[w] = lua_toboolean(T, -1);
                if (w) fbCi += (int)st().fb[eqf::FB_STACK];
                lua_settop(L, top);
                gc_on(L);
            }
            CHECK(d[0] == d[1] && res[0] == 0 && res[1] == 0, "%s: %d nested calls: S allocates %llu, F %llu", tag, nest, (unsigned long long)d[0], (unsigned long long)d[1]);
        }
        CHECK(fbCi >= 1, "%s: CallInfo growth case took the engine path (%d)", tag, fbCi);
    }
    eqf::g_mode = 1;
    printf("E ok\n");

    // F: GC timing, mode 1 then mode 3 (fresh worlds each: the GC's work depends on the whole heap - string table size,
    // stacks - so both start alike). The trace has the collector's state too (gcsig: gate / gcstate, GCthreshold,
    // totalbytes, estimate, gcdept).
    for (int mode = 1; mode <= 3; mode += 2) {
        const char* code =
            "collectgarbage('collect') local fin = 0 local A, B, P1, P2 = ent(1), ent(2), pt(1,2,3), pt(1,2,3) local trace = {} "
            "local keep = {} local fm = finmt() fm.__gc = function() fin = fin + 1 end "
            "for i = 1, 3000 do "
            "  local big = string.rep('x', (i % 7) * 3000 + 17) keep[i % 5] = big "
            "  local p = finobj() "
            "  local r = (A == B) local r2 = (P1 == P2) local r3 = (A ~= B) "
            "  if i % 25 == 0 then trace[#trace + 1] = string.format('%d:%.0f:%d:%s', i, collectgarbage('count') * 1024, fin, gcsig()) end "
            "end return table.concat(trace, ',')";
        fresh_worlds();
        eqf::g_mode = mode;
        reset_stats();
        const std::string a = run(S, code), b = run(F, code);
        check_same(mode == 1 ? "F (mode 1): GC trace" : "F (mode 3): GC trace", a, b);
        if (mode == 1)
            CHECK(answered() == 9000 && fb_total() == 0 && st().gcstep > 0 && fast_total() > 0, "F: all fast (%llu), %llu of them after a GC step",
                  (unsigned long long)answered(), (unsigned long long)st().gcstep);
        else
            CHECK(answered() == 9000 && fb_total() == 0 && st().gcstep == 0 && st().stepFast > 0 && st().dueClosed == 0 && fast_total() == 9000,
                  "F (mode 3): all fast (%llu), %llu after a real GC step (engine continuation %llu, gate closed %llu)",
                  (unsigned long long)fast_total(), (unsigned long long)st().stepFast, (unsigned long long)st().gcstep,
                  (unsigned long long)st().dueClosed);
        CHECK(last_fin(a) > 100, "F: finalizers ran (%d)", last_fin(a));
    }
    eqf::g_mode = 1;
    printf("F ok\n");

    // G: engine-path shapes (stand-in engine function: their stock path raises or allocates)
    {
        eqf::g_opOrig = fake_op;
        // (a mutant answering a const pair would end in the engine's error path, which this image cannot run: those two use
        // the class with the stand-in entry, taken for the engine's Entity entry meanwhile)
        struct Case { const char* code; int why; bool fakeEntry; };
        const Case cases[] = {
            { "return ent(1, true, 'eqt_cls_EntFake') == ent(1)", eqf::FB_CONST, true },
            { "return ent(1, false, 'eqt_cls_EntFake') == ent(1, true)", eqf::FB_CONST, true },
            { "return noholder() == ent(1)", eqf::FB_HOLDER },
            { "return ent(1) == noholder()", eqf::FB_HOLDER },
            { "return ent(1, false, 'eqt_cls_EntOver') == ent(1)", eqf::FB_OVERLOAD },
            { "return eqop()(ent(1), ent(1), 3)", eqf::FB_SHAPE },
            { "return eqop()(ent(1))", eqf::FB_SHAPE },
            { "return op_eq_unary(ent(1), ent(1))", eqf::FB_SHAPE },
            { "return op_lt(ent(1), ent(1))", eqf::FB_OTHER_OP },
            { "return eqop()(5, ent(1))", eqf::FB_NOT_INSTANCE },
            { "return eqop()(newproxy(true), ent(1))", eqf::FB_NOT_INSTANCE },
            { "return eqop()(ent(1), {})", eqf::FB_ARG2 },
            { "return eqop()(pt(1,2,3), newproxy(false))", eqf::FB_ARG2 },
        };
        for (const Case& c : cases) {
            reset_stats(); g_fakeOpCalls = 0; g_fakeOpTop = -1;
            lua_gc(F.L, 2, 0);                             // no GC step due (a mutant answering these must not reach the engine's error paths)
            const eqf::cfn_t entry0 = eqf::g_entry[0];
            if (c.fakeEntry) eqf::g_entry[0] = fake_entry;
            const std::string r = run(F, c.code);
            eqf::g_entry[0] = entry0;
            const int topExp = strstr(c.code, ", 3)") ? 3 : strstr(c.code, "eqop()(ent(1))") ? 1 : 2;
            CHECK((r == "true" || r == "engine") && g_fakeOpCalls == 1 && g_fakeOpTop == topExp && st().fb[c.why] == 1 && fast_total() == 0,
                  "G: '%s' -> engine path (%s %llu, stand-in %d, top %d, answer %s)", c.code, eqf::kFbName[c.why],
                  (unsigned long long)st().fb[c.why], g_fakeOpCalls, g_fakeOpTop, r.c_str());
        }
        eqf::g_opOrig = (eqf::cfn_t)(E + eqf::kRvaOp);
    }
    printf("G ok\n");

    // H: a failing holder get() -> stock's tail (the class's own closure, here a stand-in entry)
    {
        const eqf::cfn_t realEntry = eqf::g_entry[0];
        eqf::g_entry[0] = fake_entry;                      // F treats the stand-in as "the engine's Entity entry"
        const char* code = "local a, p = ent(1, false, 'eqt_cls_EntFake'), pt(1,2,3) return tostring(a == p) .. tostring(a ~= p)";
        int calls[2], tops[2]; std::string r[2];
        for (int w = 0; w < 2; w++) {
            reset_stats(); g_fakeEntryCalls = 0; g_fakeEntryTop = -1;
            r[w] = run(w ? F : S, code);
            calls[w] = g_fakeEntryCalls; tops[w] = g_fakeEntryTop;
        }
        eqf::g_entry[0] = realEntry;
        CHECK(r[0] == "truefalse" && r[1] == r[0] && calls[0] == 2 && calls[1] == 2 && tops[0] == 2 && tops[1] == 2,
              "H: S %s (%d calls), F %s (%d calls, top %d)", r[0].c_str(), calls[0], r[1].c_str(), calls[1], tops[1]);
        { std::string why; for (int i = 1; i < eqf::FB_COUNT; i++) if (st().fb[i]) { why += eqf::kFbName[i]; why += " "; why += std::to_string(st().fb[i]); why += "; "; }
          CHECK(st().tail + st().gcstep == 2 && fast_total() == 0 && fb_total() == 0, "H: F took the tail twice (%llu; fast %llu; engine path: %s)", (unsigned long long)st().tail, (unsigned long long)fast_total(), why.c_str()); }
    }
    printf("H ok\n");

    // I: verify mode, census chain
    {
        reset_stats();
        eqf::g_mode = 2;
        const std::string rs = run(S, kMain), rf = run(F, kMain);
        CHECK(rf == rs, "I: verify answers = stock");
        CHECK(st().verified == 190 && st().mismatch == 0 && fast_total() == 190 && st().fast[0] == 8 && st().fast[1] == 182,
              "I: verified %llu, mismatches %llu, fast answers computed %llu (Entity %llu, Point3 %llu)", (unsigned long long)st().verified,
              (unsigned long long)st().mismatch, (unsigned long long)fast_total(), (unsigned long long)st().fast[0], (unsigned long long)st().fast[1]);
        reset_stats();
        eqf::g_opOrig = fake_true;                         // an "engine" that disagrees: counted, and its answer is used
        const std::string r = run(F, "local a, b = ent(1), ent(2) return a == b");
        eqf::g_opOrig = (eqf::cfn_t)(E + eqf::kRvaOp);
        CHECK(r == "true" && st().mismatch == 1 && st().verified == 1, "I: a disagreement is counted (%s, %llu)", r.c_str(), (unsigned long long)st().mismatch);
        eqf::g_mode = 1;
        reset_stats(); g_censusCalls = 0;
        eqf::g_census = census_stub; eqf::g_opOrig = fake_op;   // op_lt: the engine raises "No such operator" (stand-in)
        run(F, "local a, b = ent(1), ent(2) local x = (a == b) local y = op_lt(a, b) local z = (a ~= b)");
        eqf::g_census = nullptr; eqf::g_opOrig = (eqf::cfn_t)(E + eqf::kRvaOp);
        CHECK(g_censusCalls == 3 && st().calls == 3, "I: lb_census chain called once per call (%d)", g_censusCalls);
        // the layout probe failed (a Lua DLL with other object layouts): every == is the engine's
        reset_stats();
        eqf::g_layout = -1;
        const std::string rl = run(F, kMain);
        eqf::g_layout = 2;
        CHECK(rl == rs && st().fb[eqf::FB_LAYOUT] == 190 && answered() == 0, "I: layout off -> the engine answers all (%llu)",
              (unsigned long long)st().fb[eqf::FB_LAYOUT]);
        // other threads count apart
        // finish the collector's cycle (a full collection can leave its sweep to the incremental steps): no step due next
        lua_gc(F.L, 2, 0);
        for (int i = 0; i < 100000 && !lua_gc(F.L, 5, 0); i++) {}
        {
            const uint8_t* g = *(const uint8_t* const*)((const uint8_t*)F.L + eqf::kLG);
            const uint64_t tb = *(const uint64_t*)(g + eqf::g_offTotal), th = *(const uint64_t*)(g + eqf::g_offThresh);
            CHECK(tb == mem(F.L) && th > tb && !eqf::gc_due(F.L), "I: the probed GC counters are the state's (totalbytes %llu = %llu, threshold %llu, offsets 0x%X / 0x%X)",
                  (unsigned long long)tb, (unsigned long long)mem(F.L), (unsigned long long)th, eqf::g_offTotal, eqf::g_offThresh);
        }
        reset_stats();
        const DWORD me = g_tid; g_tid = 1;
        run(F, "local a, b = ent(1), ent(2) local x = (a == b)");
        g_tid = me;
        { std::string why; for (int i = 1; i < eqf::FB_COUNT; i++) if (eqf::g_oth.fb[i]) { why += eqf::kFbName[i]; why += " "; why += std::to_string(eqf::g_oth.fb[i]); why += "; "; }
          CHECK(eqf::g_oth.fast[0] == 1 && st().calls == 0, "I: other threads counted apart (fast %llu, after a GC step %llu, calls %llu, server %llu; %s)",
                (unsigned long long)eqf::g_oth.fast[0], (unsigned long long)eqf::g_oth.gcstep, (unsigned long long)eqf::g_oth.calls,
                (unsigned long long)st().calls, why.c_str()); }
        FILE* tf = tmpfile();
        if (tf) {
            eqf::summary(tf, 10); rewind(tf);
            char buf[4096] = ""; fread(buf, 1, sizeof buf - 1, tf); fclose(tf);
            CHECK(strstr(buf, "eq_fast\t1\n") && strstr(buf, "eq_fast_other_threads_fast\t1\n") && strstr(buf, "eq_fast_fallback_stack_growth\t0\n"),
                  "I: summary rows");
        }
        g_log.clear(); eqf::log_minute(10);
        CHECK(!g_log.empty() && g_log.front().find("eq_fast (server thread):") == 0, "I: minute log");
    }
    printf("I ok\n");

    // J: the fallback diagnostic (rows by reason, class, "__eq" value, function object)
    {
        memset(&eqf::g_dSrv, 0, sizeof eqf::g_dSrv); memset(&eqf::g_dOth, 0, sizeof eqf::g_dOth);
        reset_stats(); g_fakeExecCalls = 0;
        // a function object with another f (3 calls), a Lua override (2), an overload chain (1), arg 1 a number (1);
        // other operators and fast answers are not rows
        run(F, "local A, B = ent(1, false, 'eqt_cls_EntOtherF'), ent(2) local x = (A == B) local y = (A ~= B) local z = (A == B) "
               "local P, Q = pt(1,2,3), pt(1,2,3) local w = (P == Q) local v = (ent(3) == ent(4)) return 1");
        run(F, "local E1, E2 = ent(1), ent(2) local C = envof(E1) local orig = rawget(C, '__eq') "
               "rawset(C, '__eq', function() return true end) local r, r2 = (E1 == E2), (E1 ~= E2) rawset(C, '__eq', orig) return 1");
        eqf::g_opOrig = fake_op;                           // the engine raises / formats errors here: stand-in
        run(F, "local a = (ent(1, false, 'eqt_cls_EntOver') == ent(1)) local b = eqop()(5, ent(1)) local c = op_lt(ent(1), ent(2)) return 1");
        eqf::g_opOrig = (eqf::cfn_t)(E + eqf::kRvaOp);
        eqf::DiagRow rows[eqf::kDiagTop];
        const int n = eqf::diag_top(eqf::g_dSrv, rows);
        CHECK(n == 4 && eqf::diag_used(eqf::g_dSrv) == 4 && eqf::g_dSrv.overflow == 0 && eqf::g_dSrv.faults == 0 && answered() == 2,
              "J: 4 rows (%d, used %d, overflow %lld, faults %lld), answered fast %llu", n, eqf::diag_used(eqf::g_dSrv), (long long)eqf::g_dSrv.overflow,
              (long long)eqf::g_dSrv.faults, (unsigned long long)answered());
        if (n == 4) {
            const eqf::DiagKey& a = rows[0].k;
            CHECK(rows[0].n == 3 && a.why == eqf::FB_NOT_ENGINE && !strcmp(rows[0].cls, "Entity") && a.kind == 3 && a.vtt == eqf::T_FUN
                  && a.fn == (uint64_t)(E + eqf::kSpec[0].entryThunk) && a.vt == (uint64_t)(E + eqf::kSpec[0].vtable)
                  && a.entry == (uint64_t)(E + eqf::kSpec[0].entryThunk) && a.f == (uint64_t)fake_exec && a.next == 0
                  && a.crep == (uint64_t)&g_crepEntity && a.a1tt == eqf::T_UD,
                  "J: other f row (%llu, %s, %s, kind %u)", (unsigned long long)rows[0].n, eqf::kFbName[a.why], rows[0].cls, a.kind);
            const eqf::DiagKey& b = rows[1].k;
            CHECK(rows[1].n == 2 && b.why == eqf::FB_NOT_ENGINE && !strcmp(rows[1].cls, "Entity") && b.kind == 1 && b.fn == 0 && b.vt == 0,
                  "J: Lua override row (%llu, kind %u)", (unsigned long long)rows[1].n, b.kind);
            const eqf::DiagKey& o = rows[2].k.why == eqf::FB_OVERLOAD ? rows[2].k : rows[3].k;
            const eqf::DiagKey& x = rows[2].k.why == eqf::FB_OVERLOAD ? rows[3].k : rows[2].k;
            CHECK(rows[2].n == 1 && rows[3].n == 1 && o.why == eqf::FB_OVERLOAD && o.next == 1 && o.kind == 3
                  && o.f == (uint64_t)(E + eqf::kSpec[0].execThunk), "J: overload row (next %u)", o.next);
            CHECK(x.why == eqf::FB_NOT_INSTANCE && x.crep == 0 && x.a1tt == eqf::T_NUM && x.vtt == 0xFF,
                  "J: arg 1 not an instance row (why %u, type %u)", x.why, x.a1tt);
            char line[400]; eqf::diag_line(line, sizeof line, rows[0]);
            CHECK(strstr(line, "3\tnot_engine_eq\tEntity\tluabind_function\tfn=0x884CE\tvt=0x1D4BD00\tentry=0x884CE\tf=hook+0x") == line
                  && strstr(line, "\tnext=0"), "J: row text, RVAs (%s)", line);
            eqf::DiagRow ox; ox.n = 1; ox.k = o; strcpy_s(ox.cls, "Entity");
            eqf::diag_line(line, sizeof line, ox);
            CHECK(strstr(line, "\toverloaded\tEntity\tluabind_function\tfn=0x884CE\tvt=0x1D4BD00\tentry=0x884CE\tf=0x743F2\tnext=1"),
                  "J: overload row text (%s)", line);
            for (int i = 0; i < 4; i++) if (rows[i].k.why == eqf::FB_NOT_INSTANCE) {
                eqf::diag_line(line, sizeof line, rows[i]);
                CHECK(strstr(line, "1\tnot_instance\t<arg1 number>\tnot_looked_up\tfn=-\tvt=-\tentry=-\tf=-\tnext=0") == line, "J: (%s)", line);
            }
        }
        // the other threads' table; a failed layout check is not a row
        const DWORD me = g_tid; g_tid = 1;
        run(F, "local A, B = ent(1, false, 'eqt_cls_EntOtherF'), ent(2) local x = (A == B) return 1");
        g_tid = me;
        eqf::g_layout = -1;
        run(F, "local A, B = ent(1, false, 'eqt_cls_EntOtherF'), ent(2) local x = (A == B) return 1");
        eqf::g_layout = 2;
        {
            eqf::DiagRow r2[eqf::kDiagTop];
            const int n2 = eqf::diag_top(eqf::g_dSrv, r2);
            CHECK(eqf::diag_used(eqf::g_dOth) == 1 && n2 == 4 && r2[0].n == 3 && st().fb[eqf::FB_LAYOUT] == 1,
                  "J: other threads apart (%d), the failed layout check is not counted in a row (%d rows, first %llu)",
                  eqf::diag_used(eqf::g_dOth), n2, (unsigned long long)r2[0].n);
        }
        FILE* tf = tmpfile();
        if (tf) {
            eqf::summary(tf, 10); rewind(tf);
            static char buf[16384]; const size_t got = fread(buf, 1, sizeof buf - 1, tf); buf[got] = 0; fclose(tf);
            CHECK(strstr(buf, "eq_fast_diag_server_keys\t4\n") && strstr(buf, "eq_fast_diag_server_01\t3\tnot_engine_eq\tEntity\tluabind_function\tfn=0x884CE\t")
                  && strstr(buf, "eq_fast_diag_server_02\t2\tnot_engine_eq\tEntity\tlua_function\t") && strstr(buf, "eq_fast_diag_server_04\t1\t")
                  && !strstr(buf, "eq_fast_diag_server_05") && strstr(buf, "eq_fast_diag_other_keys\t1\n")
                  && strstr(buf, "eq_fast_diag_other_01\t1\tnot_engine_eq\tEntity\tluabind_function\t"), "J: summary rows");
        }
        g_log.clear(); eqf::log_minute(10);
        CHECK(logged("eq_fast engine path by arg-1 class, server thread (top 4 of 4 keys") && logged("  eq_fast fb 01\t3\tnot_engine_eq\tEntity\t")
              && logged("eq_fast engine path by arg-1 class, other threads (top 1 of 1 keys") && g_log.size() == 1 + 1 + 4 + 1 + 1,
              "J: minute log rows (%zu lines)", g_log.size());
    }
    printf("J ok\n");

    // K: eq_fast=3 (the == whose first GC check is due) and Radiant's GC gate (see the file comment)
    {
        const eqf::cfn_t realOp = (eqf::cfn_t)(E + eqf::kRvaOp);
        const std::string kMainDue = std::string("gcrestart() ") + kMain;   // GCthreshold = totalbytes after the chunk is parsed
        CHECK(eqf::g_offGate == 0x29, "K1: the probe found the GC gate byte at +0x%X (expected +0x29)", eqf::g_offGate);

        // K2: gate closed, every GC check due: no step anywhere; mode 3 answers all fast, mode 1 takes the continuation
        for (int mode = 1; mode <= 3; mode += 2) {
            fresh_worlds(); eqf::g_mode = mode; reset_stats();
            std::string r[2], sig[2];
            for (int w = 0; w < 2; w++) {
                lua_State* L = (w ? F : S).L;
                lua_gc(L, 8, 1); lua_gc(L, 1, 0);          // gate closed, then GCthreshold = totalbytes
                r[w] = run(w ? F : S, kMainDue.c_str());
                sig[w] = run(w ? F : S, "return gcsig()");
                lua_gc(L, 8, 0);
            }
            CHECK(r[0] == r[1] && r[0].find("ERR") == std::string::npos && sig[0] == sig[1] && sig[0].compare(0, 2, "01") == 0,
                  "K2 (mode %d): S == F answers and GC state (S %s, F %s)", mode, sig[0].c_str(), sig[1].c_str());
            CHECK(st().dueClosed == 190 && st().dueOpen == 0 && fb_total() == 0
                  && (mode == 3 ? fast_total() == 190 && st().gcstep == 0 && st().stepFast == 0 : st().gcstep == 190 && fast_total() == 0),
                  "K2 (mode %d): due with the gate closed %llu, fast %llu, continuation %llu", mode, (unsigned long long)st().dueClosed,
                  (unsigned long long)fast_total(), (unsigned long long)st().gcstep);
        }

        // K3: closed / open windows (the engine's tick): debt piles up while closed and is paid back step by step while open
        const char* kWin =
            "collectgarbage('collect') local fin = 0 local A, B, P1, P2 = ent(1), ent(2), pt(1,2,3), pt(1,2,3) local trace = {} "
            "local keep = {} local fm = finmt() fm.__gc = function() fin = fin + 1 end "
            "for i = 1, 3000 do "
            "  if i % 50 == 1 then gate(1) elseif i % 50 == 31 then gate(0) end "
            "  local big = string.rep('x', (i % 7) * 3000 + 17) keep[i % 5] = big "
            "  local p = finobj() "
            "  local r = (A == B) local r2 = (P1 == P2) local r3 = (A ~= B) "
            "  if i % 25 == 0 then trace[#trace + 1] = string.format('%d:%.0f:%d:%s', i, collectgarbage('count') * 1024, fin, gcsig()) end "
            "end gate(0) return table.concat(trace, ',')";
        for (int mode = 1; mode <= 3; mode += 2) {
            fresh_worlds(); eqf::g_mode = mode; reset_stats();
            const std::string a = run(S, kWin), b = run(F, kWin);
            check_same(mode == 1 ? "K3 (mode 1): gate windows trace" : "K3 (mode 3): gate windows trace", a, b);
            CHECK(answered() == 9000 && fb_total() == 0 && st().dueClosed > 0 && st().dueOpen > 0 && last_fin(a) > 100
                  && (mode == 3 ? st().gcstep == 0 && st().stepFast > 0 && fast_total() == 9000 : st().gcstep == st().dueClosed + st().dueOpen),
                  "K3 (mode %d): fast %llu (after a real step %llu), continuation %llu; due: gate closed %llu, open %llu; finalizers %d", mode,
                  (unsigned long long)fast_total(), (unsigned long long)st().stepFast, (unsigned long long)st().gcstep,
                  (unsigned long long)st().dueClosed, (unsigned long long)st().dueOpen, last_fin(a));
        }

        // K4: finalizers acting during the step: a call hook toggled, the class closure's function object swapped (another f:
        // the engine's invoke then answers true for different entities), 300-deep recursion (stack and CallInfo moved)
        const char* kFin =
            "collectgarbage('collect') local fin, hooks, acc = 0, 0, 0 local A, B, P1, P2 = ent(1), ent(2), pt(1,2,3), pt(1,2,4) "
            "local cl = rawget(envof(A), '__eq') local origfo = cgetup(cl, 1) local altfo = fo_other() "
            "local function hk() hooks = hooks + 1 end "
            "local function rec(n) if n > 0 then return rec(n - 1) + 1 end return 0 end "
            "local keep, trace, phase = {}, {}, 0 "
            // one step runs a batch of finalizers: the hook (phase 0) and the swap (phase 1) in separate windows, so neither
            // hides the other (the hook is checked first), and both undone out here
            "local fm = finmt() fm.__gc = function() "
            "  fin = fin + 1 local m = fin % 11 "
            "  if phase == 0 then if m == 1 then debug.sethook(hk, 'c') end elseif m == 6 then csetup(cl, 1, altfo) end "
            "  if m == 9 then rec(300) end "
            "end "
            "for i = 1, 3000 do "
            "  if i % 50 == 1 then gate(1) elseif i % 50 == 21 then gate(0) end "
            "  phase = (i % 200 < 100) and 0 or 1 "
            "  if i % 3 == 0 then csetup(cl, 1, origfo) debug.sethook() end "
            "  local big = string.rep('y', (i % 5) * 2500 + 9) keep[i % 4] = big "
            "  local p, q = finobj(), finobj() "
            "  local r, r2, r3 = (A == B), (P1 == P2), (A ~= B) "
            "  acc = (acc * 7 + (r and 1 or 0) + (r2 and 2 or 0) + (r3 and 4 or 0)) % 1000000007 "
            "  if i % 25 == 0 then trace[#trace + 1] = string.format('%d:%.0f:%d:%d:%d:%s', i, collectgarbage('count') * 1024, fin, hooks, acc, gcsig()) end "
            "end debug.sethook() csetup(cl, 1, origfo) gate(0) return table.concat(trace, ',')";
        for (int mode = 1; mode <= 3; mode += 2) {
            fresh_worlds(); eqf::g_mode = mode; reset_stats(); g_fakeExecCalls = 0;
            const std::string a = run(S, kFin);
            const int sExec = g_fakeExecCalls;
            const std::string b = run(F, kFin);
            check_same(mode == 1 ? "K4 (mode 1): finalizer actions trace" : "K4 (mode 3): finalizer actions trace", a, b);
            CHECK(g_fakeExecCalls == 2 * sExec && sExec > 0 && st().fb[eqf::FB_HOOK] > 0 && st().fb[eqf::FB_NOT_ENGINE] > 0 && last_fin(a) > 100
                  && (mode == 3 ? st().stepFast > 0 && st().gcstep > 0 && st().dueClosed > 0 : st().stepFast == 0),
                  "K4 (mode %d): other f ran %d / %d, engine path: hook %llu, other f %llu; fast %llu (after a real step %llu), "
                  "continuation after a step %llu, due with the gate closed %llu", mode, sExec, g_fakeExecCalls - sExec,
                  (unsigned long long)st().fb[eqf::FB_HOOK], (unsigned long long)st().fb[eqf::FB_NOT_ENGINE], (unsigned long long)fast_total(),
                  (unsigned long long)st().stepFast, (unsigned long long)st().gcstep, (unsigned long long)st().dueClosed);
        }

        // K5: a finalizer flipping the operator closure's upvalue 2 (luabind's "unary" flag): after the step stock reads it
        // again (true: lua_remove(L, 3), one argument). The class's entry is a stand-in returning its argument count, F
        // takes it for the engine's Entity entry; `A == P` fails the holder get(), so every call ends in that entry.
        const char* kUp =
            "collectgarbage('collect') local fin, acc = 0, 0 local op = eqop() local A, P = ent(1, false, 'eqt_cls_EntTop'), pt(1,2,3) "
            "local keep, trace = {}, {} "
            "local fm = finmt() fm.__gc = function() fin = fin + 1 local m = fin % 5 "
            "  if m == 2 then csetup(op, 2, true) end end "
            "for i = 1, 2000 do "
            "  if i % 40 == 1 then gate(1) elseif i % 40 == 21 then gate(0) end "
            "  if i % 3 == 0 then csetup(op, 2, false) end "
            "  local big = string.rep('z', (i % 6) * 2000 + 5) keep[i % 3] = big "
            "  local p = finobj() "
            "  local n1, n2 = op(A, P), op(A, P) "
            "  acc = (acc * 5 + n1 * 2 + n2) % 1000000007 "
            "  if i % 25 == 0 then trace[#trace + 1] = string.format('%d:%.0f:%d:%d:%s', i, collectgarbage('count') * 1024, fin, acc, gcsig()) end "
            "end csetup(op, 2, false) gate(0) return table.concat(trace, ',')";
        const eqf::cfn_t realEntry = eqf::g_entry[0];
        for (int mode = 1; mode <= 3; mode += 2) {
            fresh_worlds(); eqf::g_mode = mode; reset_stats();
            eqf::g_entry[0] = fake_entry_top;
            const std::string a = run(S, kUp), b = run(F, kUp);
            eqf::g_entry[0] = realEntry;
            check_same(mode == 1 ? "K5 (mode 1): upvalue 2 flipped by finalizers" : "K5 (mode 3): upvalue 2 flipped by finalizers", a, b);
            CHECK(st().fb[eqf::FB_SHAPE] > 0 && st().tail > 0 && st().gcstep > 0 && fast_total() == 0 && last_fin(a) > 100,
                  "K5 (mode %d): engine path (upvalue 2 true) %llu, tail %llu, continuation after a step %llu", mode,
                  (unsigned long long)st().fb[eqf::FB_SHAPE], (unsigned long long)st().tail, (unsigned long long)st().gcstep);
        }
        // K5b: the same flips with a pair whose get() succeeds (`A == B`, both of the stand-in's class): F answers those fast
        // (a boolean) where S calls the stand-in (its argument count), so only the one-argument calls are compared: a flip
        // during the step must send mode 3 to stock's continuation, not to the fast answer (neither side allocates)
        const char* kUp2 =
            "collectgarbage('collect') local fin, ones = 0, 0 local op = eqop() "
            "local A, B = ent(1, false, 'eqt_cls_EntTop'), ent(2, false, 'eqt_cls_EntTop') local keep, trace = {}, {} "
            "local fm = finmt() fm.__gc = function() fin = fin + 1 if fin % 5 == 2 then csetup(op, 2, true) end end "
            "for i = 1, 2000 do "
            "  if i % 40 == 1 then gate(1) elseif i % 40 == 21 then gate(0) end "
            "  if i % 3 == 0 then csetup(op, 2, false) end "
            "  local big = string.rep('w', (i % 6) * 2000 + 5) keep[i % 3] = big "
            "  local p = finobj() "
            "  local n1, n2 = op(A, B), op(A, B) "
            "  if n1 == 1 then ones = ones + 1 end if n2 == 1 then ones = ones + 1 end "
            "  if i % 25 == 0 then trace[#trace + 1] = string.format('%d:%.0f:%d:%d:%s', i, collectgarbage('count') * 1024, fin, ones, gcsig()) end "
            "end csetup(op, 2, false) gate(0) return table.concat(trace, ',')";
        for (int mode = 1; mode <= 3; mode += 2) {
            fresh_worlds(); eqf::g_mode = mode; reset_stats();
            eqf::g_entry[0] = fake_entry_top;
            const std::string a = run(S, kUp2), b = run(F, kUp2);
            eqf::g_entry[0] = realEntry;
            check_same(mode == 1 ? "K5b (mode 1): one-argument calls" : "K5b (mode 3): one-argument calls", a, b);
            CHECK(st().fb[eqf::FB_SHAPE] > 0 && fast_total() > 0 && st().gcstep > 0 && last_fin(a) > 100 && (mode == 1 || st().stepFast > 0),
                  "K5b (mode %d): engine path (upvalue 2 true) %llu, fast %llu (after a real step %llu), continuation after a step %llu",
                  mode, (unsigned long long)st().fb[eqf::FB_SHAPE], (unsigned long long)fast_total(), (unsigned long long)st().stepFast,
                  (unsigned long long)st().gcstep);
        }

        // K6: verify mode - gate closed + due: the engine's code left the GC counters alone; an allocating "engine" is
        // counted; gate open + due is counted
        fresh_worlds(); eqf::g_mode = 2; reset_stats();
        lua_gc(S.L, 8, 1); lua_gc(S.L, 1, 0);
        const std::string rs = run(S, kMainDue.c_str());
        lua_gc(S.L, 8, 0);
        lua_gc(F.L, 8, 1); lua_gc(F.L, 1, 0);
        const std::string rv = run(F, kMainDue.c_str());
        CHECK(rv == rs && st().verified == 190 && st().mismatch == 0 && st().dueClosed == 190 && st().gcVerified == 190 && st().gcMismatch == 0,
              "K6: verify, gate closed + due: verified %llu, mismatches %llu, GC checked %llu, GC mismatches %llu", (unsigned long long)st().verified,
              (unsigned long long)st().mismatch, (unsigned long long)st().gcVerified, (unsigned long long)st().gcMismatch);
        reset_stats();
        eqf::g_opOrig = fake_alloc_op;
        const std::string ra = run(F, "local a, b = ent(1), ent(2) return tostring(a == b)");
        eqf::g_opOrig = realOp;
        lua_gc(F.L, 8, 0);
        CHECK(ra == "false" && st().mismatch == 0 && st().gcMismatch == 1 && st().gcVerified == 0, "K6: an allocating engine is a GC mismatch (%llu, answer %s)",
              (unsigned long long)st().gcMismatch, ra.c_str());
        reset_stats();
        const std::string ro = run(F, "local a, b = ent(1), ent(2) gcrestart() return tostring(a == b)");
        CHECK(ro == "false" && st().dueOpen == 1 && st().dueClosed == 0 && st().gcVerified == 0 && st().gcMismatch == 0,
              "K6: gate open + due counted (%llu)", (unsigned long long)st().dueOpen);
        eqf::g_mode = 1;
        FILE* tf = tmpfile();
        if (tf) {
            eqf::summary(tf, 10); rewind(tf);
            static char buf[16384]; const size_t got = fread(buf, 1, sizeof buf - 1, tf); buf[got] = 0; fclose(tf);
            CHECK(strstr(buf, "eq_fast_gc_gate_offset\t41\n") && strstr(buf, "eq_fast_gc_due_gate_open\t1\n") && strstr(buf, "eq_fast_gc_mismatches\t0\n")
                  && strstr(buf, "eq_fast_after_gc_step_fast\t0\n"), "K6: summary rows");
        }
    }
    printf("K ok\n");

    // T: timing
    {
        const char* code =
            "local A, B = %s local N = 2000000 local t0 = qpc() for i = 1, N do local _ = (A == B) end local t1 = qpc() "
            "for i = 1, N do local _ = (A == A) end local t2 = qpc() return string.format('%%.1f', ((t1 - t0) - (t2 - t1)) / N * 1e9)";
        const char* pairs[2] = { "ent(1), ent(2)", "pt(1,2,3), pt(1,2,3)" };
        for (int k = 0; k < 2; k++) {
            char c[512]; sprintf_s(c, code, pairs[k]);
            double best[2] = { 1e9, 1e9 };
            for (int rep = 0; rep < 5; rep++)
                for (int w = 0; w < 2; w++) { const double ns = atof(run(w ? F : S, c).c_str()); if (ns < best[w]) best[w] = ns; }
            printf("T: %s ==: stock %.1f ns, eq_fast %.1f ns per call (loop overhead subtracted, best of 5)\n", k ? "Point3" : "Entity", best[0], best[1]);
            CHECK(best[1] < best[0], "T: %s fast path is faster", k ? "Point3" : "Entity");
        }
        // the GC due with its gate closed (the engine's tick outside its Lua update): stock, mode 1, mode 3
        const char* codeDue =
            "gate(1) collectgarbage('restart') local A, B = %s local N = 1000000 local t0 = qpc() for i = 1, N do local _ = (A == B) end "
            "local t1 = qpc() for i = 1, N do local _ = (A == A) end local t2 = qpc() gate(0) "
            "return string.format('%%.1f', ((t1 - t0) - (t2 - t1)) / N * 1e9)";
        for (int k = 0; k < 2; k++) {
            char c[512]; sprintf_s(c, codeDue, pairs[k]);
            double best[3] = { 1e9, 1e9, 1e9 };
            for (int rep = 0; rep < 5; rep++)
                for (int v = 0; v < 3; v++) {
                    eqf::g_mode = v == 2 ? 3 : 1; reset_stats();
                    const double ns = atof(run(v ? F : S, c).c_str());
                    if (ns < best[v]) best[v] = ns;
                    CHECK(v == 0 || st().dueClosed >= 1000000, "T: GC due with the gate closed at every == (%llu)", (unsigned long long)st().dueClosed);
                }
            eqf::g_mode = 1;
            printf("T: %s == with the GC due, gate closed: stock %.1f ns, eq_fast=1 %.1f ns, eq_fast=3 %.1f ns per call (best of 5)\n",
                   k ? "Point3" : "Entity", best[0], best[1], best[2]);
            CHECK(best[2] < best[1] && best[2] < best[0], "T: %s mode 3 is faster with the GC due", k ? "Point3" : "Entity");
        }
    }

    printf("%d checks, %d failed\n", g_checks, g_fail);
    return g_fail ? 1 : 0;
}
