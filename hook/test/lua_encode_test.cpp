// lua_encode_test.cpp - offline test of lua_encode_fast (hook\src\lua_encode.h) against the engine's OWN encoder.
// The engine (stonehearthd.dll, TDS 0x5C33BC76) is mapped as an image (LoadLibraryEx DONT_RESOLVE_DLL_REFERENCES); its
// lua-5.1.5.dll imports go to the Lua DLL under test, KERNEL32 to the real one, anything else to a stub that stops the
// test. Its CRT and static constructors never ran, so the test sets what the encoder path reads:
//   - the CRT heap handle (_malloc_base / _free_base use 0x26255D0) = the process heap;
//   - the engine's implicit TLS (the log indent 0x2A4890 writes TLS +0x120 / +0x130): a block made from the engine's
//     TLS template, in a TLS array slot of its own (_tls_index points at it);
//   - the protobuf SCCs of LuaObject / Table / Entry (0x23F4790) and Value (0x23F4748) marked initialized, and the
//     LuaObject default instance (0x2629D30, MutableExtension's prototype) built with its own constructor 0x6E64A0;
//   - the log level (0x2626AC0) stays 0: stock writes no log lines;
//   - stock's userdata converter 0x7C8980 needs luabind's class registry: a jmp sends it to a stand-in that records
//     which userdata it got (both encoders call that same address).
// Then every case runs stock's 0x7C85E0 and ours (lenc::encode_fast) on the SAME Lua value (same table identities, so
// the same next order) and compares the serialized LuaObject trees byte for byte, in remote mode (flags 2, streaming)
// and store mode (flags 0, saves). Also compared: the Lua stack top after the call, the number of __index calls (Lua
// side effects), the userdata conversions in order.
//  A. scalars at the root; strings with an embedded 0 (stock's strlen), long strings, -0.0, NaN, inf, huge numbers
//  B. tables: arrays, hashes, mixed, nested, shared subtables, cycles, table / boolean / number keys, '_' keys,
//     "__classname", userdata keys (skipped), "__fields" (remote: iterated instead), empty tables
//  C. delegated: metatables (class-like instances with __index tables and functions, __type "object" with and without
//     __saved_variables), raw __type / __saved_variables, __saved_variables chains, shared tables across delegated and
//     own parts (both directions), a delegated table first, then ours
//  D. userdata values (the stand-in): same calls in the same order
//  E. light userdata: both throw (the engine's logic_error)
//  F. fuzz: random nested values (seeded), both modes
//  G. verify mode (hk_encode with mode 2): 0 mismatches over all cases; a different tree IS reported
//  T. timing: us per encode, stock vs ours, on _sv-like tables (small / medium / large)
// Usage: lua_encode_test.exe <stonehearthd.dll> <lua-5.1.5.dll>
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <psapi.h>
#include <cstdio>
#include <cstdint>
#include <cstring>
#include <cstdlib>
#include <cstdarg>
#include <cmath>
#include <string>
#include <vector>
#include <algorithm>

struct lua_State;
static std::vector<std::string> g_log;
static void logf(const char* fmt, ...) { char b[2048]; va_list a; va_start(a, fmt); vsnprintf(b, sizeof b, fmt, a); va_end(a); g_log.push_back(b); }
static void* install_hook(uint8_t* target, const uint8_t* expect, size_t, void*, const char*, void** trampOut = nullptr) {
    void* t = memcmp(target, expect, 16) == 0 ? (void*)target : nullptr;   // the test patches nothing: "trampoline" = the function
    if (trampOut) *trampOut = t;
    return t;
}
#include "lua_encode.h"

static int g_fail, g_checks, g_cases;
static void too_many_failures() {   // a broken encoder can wreck the Lua state: stop with the summary line while it can
    printf("(stopped after %d failures)\n%d cases, %d checks, %d failures\nRESULT: FAIL\n", g_fail, g_cases, g_checks, g_fail);
    fflush(stdout);
    ExitProcess(1);
}
#define CHECK(c, ...) do { g_checks++; if (!(c)) { g_fail++; printf("  FAIL: "); printf(__VA_ARGS__); printf("\n"); \
                                                    if (g_fail >= 40) too_many_failures(); } } while (0)

// ---- the Lua API (test side) -----------------------------------------------------------------------------------------
typedef int (*cfn)(lua_State*);
#define API(name, ret, ...) typedef ret (*name##_t)(__VA_ARGS__); static name##_t name;
API(luaL_newstate, lua_State*) API(luaL_openlibs, void, lua_State*) API(luaL_loadstring, int, lua_State*, const char*)
API(lua_pcall, int, lua_State*, int, int, int) API(lua_getfield, void, lua_State*, int, const char*)
API(lua_setfield, void, lua_State*, int, const char*) API(lua_gettop, int, lua_State*) API(lua_settop, void, lua_State*, int)
API(lua_tolstring, const char*, lua_State*, int, size_t*) API(lua_touserdata, void*, lua_State*, int)
API(lua_rawgeti, void, lua_State*, int, int) API(lua_pushlightuserdata, void, lua_State*, void*)
API(lua_pushcclosure, void, lua_State*, cfn, int) API(lua_newuserdata, void*, lua_State*, size_t) API(lua_type, int, lua_State*, int)
API(lua_objlen, size_t, lua_State*, int) API(lua_tointeger, ptrdiff_t, lua_State*, int) API(lua_pushinteger, void, lua_State*, ptrdiff_t)
API(lua_close, void, lua_State*) API(lua_gc, int, lua_State*, int, int) API(lua_newthread, lua_State*, lua_State*)
API(lua_pushvalue, void, lua_State*, int) API(lua_rawseti, void, lua_State*, int, int)
#undef API
static bool load_test_api(HMODULE lua) {
#define G(n) *(FARPROC*)&n = GetProcAddress(lua, #n); if (!n) { printf("missing %s\n", #n); return false; }
    G(luaL_newstate) G(luaL_openlibs) G(luaL_loadstring) G(lua_pcall) G(lua_getfield) G(lua_setfield) G(lua_gettop) G(lua_settop)
    G(lua_tolstring) G(lua_touserdata) G(lua_rawgeti) G(lua_pushlightuserdata) G(lua_pushcclosure) G(lua_newuserdata) G(lua_type)
    G(lua_objlen) G(lua_tointeger) G(lua_pushinteger) G(lua_close) G(lua_gc) G(lua_newthread) G(lua_pushvalue) G(lua_rawseti)
#undef G
    return true;
}
static const int REG = -10000, GLOB = -10002;

// ---- the engine image ------------------------------------------------------------------------------------------------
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
static void poke(uint32_t rva, const void* p, size_t n) {
    DWORD old; VirtualProtect(E + rva, n, PAGE_EXECUTE_READWRITE, &old); memcpy(E + rva, p, n); VirtualProtect(E + rva, n, old, &old);
    FlushInstructionCache(GetCurrentProcess(), E + rva, n);
}
// the engine's implicit TLS: a block from its template in a new slot of this thread's TLS array
static void** g_oldTlsArray;
static bool setup_tls() {
    auto nt = (IMAGE_NT_HEADERS64*)(E + ((IMAGE_DOS_HEADER*)E)->e_lfanew);
    auto& dir = nt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_TLS];
    if (!dir.VirtualAddress) { printf("engine has no TLS directory\n"); return false; }
    auto tls = (IMAGE_TLS_DIRECTORY64*)(E + dir.VirtualAddress);
    const size_t raw = (size_t)(tls->EndAddressOfRawData - tls->StartAddressOfRawData), size = raw + tls->SizeOfZeroFill;
    uint8_t* block = (uint8_t*)HeapAlloc(GetProcessHeap(), HEAP_ZERO_MEMORY, (size > 0x4000 ? size : 0x4000) + 64);
    memcpy(block, (const void*)tls->StartAddressOfRawData, raw);
    void** teb = (void**)NtCurrentTeb();
    void** old = (void**)teb[0x58 / 8];
    // the loader's TLS array (its own heap: no HeapSize) has one slot per loaded module with TLS: the highest index + 1
    size_t count = 0;
    {
        HMODULE mods[512]; DWORD need = 0;
        K32EnumProcessModules(GetCurrentProcess(), mods, sizeof mods, &need);
        for (DWORD i = 0; i < need / sizeof(HMODULE) && i < 512; i++) {
            if ((uint8_t*)mods[i] == E) continue;      // the engine: mapped without the loader's TLS work
            auto b = (uint8_t*)mods[i];
            auto mnt = (IMAGE_NT_HEADERS64*)(b + ((IMAGE_DOS_HEADER*)b)->e_lfanew);
            auto& md = mnt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_TLS];
            if (!md.VirtualAddress) continue;
            const uint32_t ix = *(const uint32_t*)((IMAGE_TLS_DIRECTORY64*)(b + md.VirtualAddress))->AddressOfIndex;
            if (ix + 1 > count) count = ix + 1;
        }
        if (!old) count = 0;
    }
    void** arr = (void**)HeapAlloc(GetProcessHeap(), HEAP_ZERO_MEMORY, (count + 1) * 8);
    for (size_t i = 0; i < count && old; i++) arr[i] = old[i];
    arr[count] = block;
    g_oldTlsArray = old;
    teb[0x58 / 8] = arr;
    *(uint32_t*)tls->AddressOfIndex = (uint32_t)count;
    printf("engine TLS: template %zu + %llu zero bytes, slot %zu\n", raw, (unsigned long long)tls->SizeOfZeroFill, count);
    return true;
}
static const uint32_t kRvaHeap = 0x26255D0, kRvaSccLuaObject = 0x23F4790, kRvaSccValue = 0x23F4748, kRvaLuaObjDefault = 0x2629D30,
                      kRvaLuaObjCtor = 0x6E64A0, kRvaLogLevel = 0x2626AC0, kRvaUdConv = 0x7C8980;

// ---- the userdata stand-in --------------------------------------------------------------------------------------------
static lua_State* g_L;
static std::vector<uintptr_t> g_udCalls;
static void* g_poison;                                 // E: converting this userdata throws (as a failing engine conversion)
struct Poisoned { int code; };
static void ud_standin(void* m, lenc::LbObj* v, void* value) {
    lua_rawgeti(v->L, REG, v->ref);
    void* p = lua_touserdata(v->L, -1);
    g_udCalls.push_back((uintptr_t)p ^ ((uintptr_t)(*(const int32_t*)((uint8_t*)m + 8)) << 60));
    lua_settop(v->L, -2);
    (void)value;
    if (p && p == g_poison) throw Poisoned{ 7 };
}
// the script host check 0xC60CC0 (SaveValue; needs the game's script host): a stand-in that counts and answers g_hostOk
static int g_hostCalls, g_hostOk = 1;
static lua_State* g_hostL;
static uint64_t host_standin(void* L) { g_hostCalls++; g_hostL = (lua_State*)L; return g_hostOk ? 1 : 0; }

// ---- encode helpers --------------------------------------------------------------------------------------------------
struct Marsh { void* store; int32_t flags; int32_t pad; };
static uint8_t g_store[0x40];
struct Result { std::vector<uint8_t> bytes; bool ok = false; int topDelta = 0; int indexCalls = 0; std::vector<uintptr_t> ud; bool threw = false; };
static int index_calls() { lua_getfield(g_L, GLOB, "INDEX_CALLS"); int n = (int)lua_tointeger(g_L, -1); lua_settop(g_L, -2); return n; }
static void reset_index_calls() { lua_pushinteger(g_L, 0); lua_setfield(g_L, GLOB, "INDEX_CALLS"); }
static Result run_one(bool stock, lenc::LbObj* obj, int flags) {
    Result r;
    Marsh m{ g_store, flags, 0 };
    alignas(16) uint8_t value[lenc::VALUE_SIZE + 8];
    lenc::f_valctor(value);
    reset_index_calls();
    g_udCalls.clear();
    const int top0 = lua_gettop(obj->L);
    try {
        if (stock) ((void (*)(void*, lenc::LbObj*, void*))(E + lenc::kRvaEncode))(&m, obj, value);
        else lenc::encode_fast(&m, obj, value, lenc::g_srv);
    } catch (...) { r.threw = true; }
    r.topDelta = lua_gettop(obj->L) - top0;
    r.indexCalls = index_calls();
    r.ud = g_udCalls;
    if (!r.threw) {
        void* root = lenc::f_mutext(value + 8, lenc::kExtNumber, 11, lenc::f_objdefault(), nullptr);
        r.ok = lenc::serialize(root, r.bytes);
    }
    lenc::f_valdtor(value, 0);
    return r;
}
// the global `name` (a Lua value) as a luabind object, made by the engine's own handle ctor
struct GlobalObj {
    lenc::LbObj h{ nullptr, -2, -2 };
    GlobalObj(lua_State* L, const char* name) { lua_getfield(L, GLOB, name); lenc::f_hctor(&h, L, -1); lua_settop(L, -2); }
    ~GlobalObj() { lenc::f_hdtor(&h); }
};
static std::string hex(const std::vector<uint8_t>& b, size_t from, size_t n) {
    std::string s; char t[4];
    for (size_t i = from; i < b.size() && i < from + n; i++) { snprintf(t, sizeof t, "%02X", b[i]); s += t; }
    return s;
}
static bool g_trace;                                   // LENC_TRACE=1: a line + a heap check after each encode
static int g_quick = 1;                                // LENC_QUICK=1 (the mutants): timing loops 100x shorter
static void compare_case(const char* name, lua_State* L, const char* global, int flags, bool expectThrow = false) {
    GlobalObj o(L, global);
    const Result a = run_one(true, &o.h, flags);
    if (g_trace) printf("  [%s flags %d] stock done (heap %d)\n", name, flags, (int)HeapValidate(GetProcessHeap(), 0, nullptr));
    const Result b = run_one(false, &o.h, flags);
    if (g_trace) printf("  [%s flags %d] ours done (heap %d)\n", name, flags, (int)HeapValidate(GetProcessHeap(), 0, nullptr));
    g_cases++;
    if (expectThrow) {
        CHECK(a.threw && b.threw, "%s (flags %d): both throw (stock %d, ours %d)", name, flags, a.threw, b.threw);
        CHECK(a.topDelta == 0 && b.topDelta == 0, "%s (flags %d): stack top kept through the throw (stock %+d, ours %+d)", name, flags, a.topDelta, b.topDelta);
        CHECK(a.ud == b.ud && !a.ud.empty(), "%s (flags %d): the same conversions before the throw (stock %zu, ours %zu)", name, flags, a.ud.size(), b.ud.size());
        CHECK(a.indexCalls == b.indexCalls, "%s (flags %d): __index calls stock %d, ours %d", name, flags, a.indexCalls, b.indexCalls);
        return;
    }
    CHECK(!a.threw && !b.threw, "%s (flags %d): no exception (stock %d, ours %d)", name, flags, a.threw, b.threw);
    CHECK(a.ok && b.ok, "%s (flags %d): ByteSize == bytes written", name, flags);
    if (a.bytes != b.bytes) {
        size_t d = 0; while (d < a.bytes.size() && d < b.bytes.size() && a.bytes[d] == b.bytes[d]) d++;
        CHECK(false, "%s (flags %d): bytes differ (stock %zu, ours %zu, first at %zu: stock %s / ours %s)", name, flags, a.bytes.size(),
              b.bytes.size(), d, hex(a.bytes, d > 8 ? d - 8 : 0, 32).c_str(), hex(b.bytes, d > 8 ? d - 8 : 0, 32).c_str());
    } else g_checks++;
    CHECK(a.topDelta == 0 && b.topDelta == 0, "%s (flags %d): stack top kept (stock %+d, ours %+d)", name, flags, a.topDelta, b.topDelta);
    CHECK(a.indexCalls == b.indexCalls, "%s (flags %d): __index calls stock %d, ours %d", name, flags, a.indexCalls, b.indexCalls);
    CHECK(a.ud == b.ud, "%s (flags %d): userdata conversions (stock %zu, ours %zu)", name, flags, a.ud.size(), b.ud.size());
}
static bool run_lua(lua_State* L, const char* code) {
    if (luaL_loadstring(L, code) || lua_pcall(L, 0, 0, 0)) { printf("Lua error: %s\n", lua_tolstring(L, -1, nullptr)); lua_settop(L, -2); return false; }
    return true;
}
static int c_newud(lua_State* L) { lua_newuserdata(L, 8); return 1; }

static const char* kSetup = R"LUA(
INDEX_CALLS = 0
function counted_index(t, k) INDEX_CALLS = INDEX_CALLS + 1; return nil end
local function instance(sv) -- radiant class-like: __type / __saved_variables through __index
  local class = { __type = "object" }
  class.__index = class
  local o = setmetatable({ _private = 1, visible = 2 }, class)
  o.__saved_variables = sv
  return o
end
CASES = {}
local function add(name, v) CASES[#CASES + 1] = name; _G["C_" .. name] = v end
add("nil", nil) add("true", true) add("false", false) add("zero", 0) add("negzero", -0.0) add("half", 1.5) add("big", 1e300)
add("inf", math.huge) add("ninf", -math.huge) add("nan", 0/0) add("int", 123456789012) add("empty_string", "")
add("short", "abc") add("long", string.rep("x", 40)) add("nul", "a\0b") add("func", print)
add("empty_table", {}) add("array", {1, 2, 3, "four", true, false, 7.5})
add("hash", { name = "foo", value = 12.5, flag = true, other = false, s = string.rep("y", 33) })
add("mixed", { 1, 2, x = 3, [10] = 4, [-1] = 5, [2.5] = 6, [true] = 7, [false] = 8 })
local sub = { a = 1 }
add("shared", { p = sub, q = sub, r = { sub, sub } })
local cyc = { name = "c" } cyc.self = cyc cyc.list = { cyc, { cyc } }
add("cycle", cyc)
add("table_keys", { [{1}] = "a", [{2}] = { [{3}] = "b" } })
add("underscore", { _hidden = 1, __classname = "k", __x = 2, _ = 3, ["_"] = 4, a_b = 5, [""] = 6 })
add("ud_keys", { [newud()] = 1, ok = 2 })
add("fields_table", { __fields = { a = 1, _b = 2 }, c = 3, _d = 4 })
add("fields_false", { __fields = false, a = 1 })
add("fields_nested", { x = { __fields = { y = 2 }, z = 3 } })
add("deep", { a = { b = { c = { d = { e = { f = { g = "deep" } } } } } } })
-- delegated
add("instance_tbl", { ctrl = instance({ hp = 10, name = "bob", _x = 1 }) })
add("instance_nosv", { ctrl = setmetatable({}, { __index = { __type = "object" } }) })
add("raw_type_object", { x = { __type = "object", a = 1 } })
add("raw_type_other", { x = { __type = "other", a = 1 } })
add("raw_sv_chain", { x = { __saved_variables = { __saved_variables = { v = 7 } } } })
add("raw_sv_number", { x = { __saved_variables = 42 } })
add("raw_sv_false", { x = { __saved_variables = false, y = 1 } })
add("index_func", { m = setmetatable({ a = 1 }, { __index = counted_index }) })
add("weak", { w = setmetatable({ a = 1, b = { 2 } }, { __mode = "k" }) })
local s2 = { shared = true }
add("shared_into_delegated", { first = s2, inst = instance({ again = s2, more = { s2 } }) })
local s3 = { shared = 3 }
add("shared_from_delegated", { inst = instance({ s = s3 }), later = s3, l2 = { s3 } })
add("delegated_then_ours", { setmetatable({ q = 1 }, { __index = counted_index }), { r = 2 }, { s = 3 } })
add("root_instance", instance({ root = true }))
add("root_meta", setmetatable({ a = 1 }, { __index = counted_index }))
-- userdata values (the stand-in)
add("ud_values", { u1 = newud(), u2 = newud(), list = { newud(), newud() } })
add("ud_in_delegated", { inst = instance({ u = newud() }), u = newud() })
-- lua_encode_meta: class-likes (unclasslib: raw __type "object" on the instance, class.__index = class, the class's
-- metatable class_mt with __index = itself; radiant.class: class.__index = class, the class's metatable without __index)
CLASS_MT = {} CLASS_MT.__index = CLASS_MT CLASS_MT.__call = function() end
function uclass() local c = { __type = "class", __bases = {} } c.__class = c c.__index = c return setmetatable(c, CLASS_MT) end
function uinst(cls, fields) local o = { __type = "object", __classname = "test:ctrl" } for k, v in pairs(fields or {}) do o[k] = v end return setmetatable(o, cls) end
RC_MT = { __call = function() end }
function rclass() local c = {} c.__index = c c.__class = c return setmetatable(c, RC_MT) end
function rinst(cls, fields) local o = {} for k, v in pairs(fields or {}) do o[k] = v end o.__classname = "test:data" return setmetatable(o, cls) end
CTRL = uclass() function CTRL:method() end
DATA = rclass() DATA.kind = "data"
add("ctrl_ud", { a = uinst(CTRL, { __saved_variables = newud() }), b = uinst(CTRL, { __saved_variables = newud() }), n = 1 })
add("ctrl_list", { list = { uinst(CTRL, { __saved_variables = newud() }), uinst(CTRL, { __saved_variables = newud() }), 3 } })
add("rclass_self", { w = rinst(DATA, { id = 3, p = { x = 1, y = 2 }, _cache = 5 }), v = rinst(DATA, { id = 4 }) })
local Base = rclass() Base.kind = "base"
local Mixed = rclass() Mixed.__index = Base
add("rclass_mixin", { m = rinst(Mixed, { q = 1 }) })
local ShSv = uclass() ShSv.__saved_variables = newud()
add("sv_from_class", { s = uinst(ShSv) })
local ShSvT = rclass() ShSvT.__saved_variables = { from_class = true }
add("sv_table_from_class", { s = rinst(ShSvT, { own = 1 }), again = ShSvT.__saved_variables })
add("sv_false_shadows_class", { s = rinst(ShSv, { __saved_variables = false, k = 1 }) })
add("sv_to_string", { s = rinst(rclass(), { __saved_variables = "str" }) })
add("sv_to_number", { s = uinst(CTRL, { __saved_variables = 12.5 }) })
add("sv_to_func", { s = uinst(CTRL, { __saved_variables = print }) })
add("sv_to_true", { s = rinst(rclass(), { __saved_variables = true }) })
add("sv_two_steps", { s = rinst(rclass(), { __saved_variables = rinst(rclass(), { __saved_variables = newud() }) }) })
add("sv_to_meta_table", { s = rinst(rclass(), { __saved_variables = rinst(DATA, { z = 1, __fields = { f = 1, _g = 2 } }) }) })
local TypeCls = rclass() TypeCls.__type = "object"
add("type_from_class_nosv", { o = rinst(TypeCls, { a = 1 }) })
add("type_from_class_sv", { o = rinst(TypeCls, { __saved_variables = { inner = 1 } }) })
add("type_object_nul", { o = setmetatable({ __type = "object\0x", __saved_variables = { a = 1 } }, {}), p = setmetatable({ __type = "object\0x" }, {}) })
add("type_objectx", { o = setmetatable({ __type = "objectx", a = 1 }, {}) })
add("type_number", { o = setmetatable({ __type = 5, a = 1 }, {}) })
add("type_table", { o = rinst(DATA, { __type = { "t" }, a = 1 }) })
add("raw_object_sv_ud", { o = { __type = "object", __saved_variables = newud() }, p = { __type = "object" } })
local FC = rclass() FC.__fields = { from = "class", _u = 1 }
add("fields_from_class", { f = rinst(FC, { own = 2 }) })
-- (no truthy non-table "__fields": stock iterates it with lua_next and crashes; ours hands it to stock as before)
local FCF = rclass() FCF.__fields = false
add("fields_from_class_false", { f = rinst(FCF, { own = 2 }) })
local FN = rclass() setmetatable(FN, { __index = counted_index })
add("func_index_deep", { f = rinst(FN, { a = 1 }), g = { 1 } })
add("index_string", { s = setmetatable({ a = 1 }, { __index = "abc" }) })
local chain = {} local cur = chain
for i = 1, 40 do local nxt = {} setmetatable(cur, { __index = nxt }) cur = nxt end
cur.__type = "deep"
add("long_chain", { c = setmetatable({ a = 1 }, { __index = chain }) })
local c3 = { __saved_variables = { deep = 3 } } local c2 = setmetatable({}, { __index = c3 }) local c1 = setmetatable({}, { __index = c2 })
add("chain_3", { c = setmetatable({ a = 1 }, { __index = c1 }) })
add("meta_key", { [rinst(DATA, { k = 1 })] = "v", [uinst(CTRL, { __saved_variables = newud() })] = "ctrl" })
local shared_d = rinst(DATA, { s = 1 })
add("meta_shared", { a = shared_d, b = shared_d, c = { shared_d }, d = rinst(rclass(), { __saved_variables = shared_d }) })
add("meta_then_func", { rinst(DATA, { x = 1 }), setmetatable({ q = 1 }, { __index = counted_index }), rinst(DATA, { y = 2 }) })
add("root_ctrl", uinst(CTRL, { __saved_variables = newud() }))
add("root_rclass", rinst(DATA, { a = 1, b = { 2 } }))
-- metatables for the fuzz (no-code chains, a function __index, a long chain, weak, "object" without __saved_variables)
-- (no weak metatable: a GC between stock's run and ours could empty it; the hand case "weak" has string keys)
FUZZ_MTS = { CTRL, DATA, Mixed, TypeCls, FC, ShSv, { __index = counted_index }, { __index = chain }, {} }
)LUA";

// a random nested value (seeded), as Lua code
static const char* kFuzz = R"LUA(
local seed = ...
math.randomseed(seed)
local pool = {}
local function key()
  local r = math.random(10)
  if r <= 5 then local s = "" for i = 1, math.random(0, 20) do s = s .. string.char(math.random(95, 122)) end return s end
  if r <= 8 then return math.random(-5, 40) end
  if r == 9 then return math.random() * 100 end
  return math.random(2) == 1
end
local gen
local function val(d)
  local r = math.random(16)
  if r <= 3 then return math.random(-1000, 1000) end
  if r <= 5 then return math.random() * 1e6 end
  if r <= 7 then local s = "" for i = 1, math.random(0, 40) do s = s .. string.char(math.random(32, 126)) end return s end
  if r == 8 then return math.random(2) == 1 end
  if r == 9 and #pool > 0 then return pool[math.random(#pool)] end
  if r == 10 and d < 4 then return setmetatable(gen(d + 1), { __index = counted_index }) end
  if r == 11 then return newud() end
  if r == 12 and d < 4 then local t = gen(d + 1) t.__fields = gen(d + 2) return t end
  if r == 13 and d < 4 then return setmetatable(gen(d + 1), FUZZ_MTS[math.random(#FUZZ_MTS)]) end
  if r == 14 and d < 4 then
    local t = gen(d + 1)
    -- (only ends that never get a __saved_variables of their own: a chain back to t would hang stock's loop)
    local s = math.random(4)
    local shared_end = { shared_end = math.random(100) }
    if s == 3 then pool[#pool + 1] = shared_end end
    t.__saved_variables = (s == 1 and newud()) or (s == 2 and false) or (s == 3 and shared_end) or gen(d + 2)
    return setmetatable(t, FUZZ_MTS[math.random(#FUZZ_MTS)])
  end
  if d < 5 then return gen(d + 1) end
  return "leaf"
end
gen = function(d)
  local t = {}
  pool[#pool + 1] = t
  for i = 1, math.random(0, 8) do t[i] = val(d) end
  for i = 1, math.random(0, 12) do
    local k = key()
    if math.random(20) == 1 and #pool > 0 then k = pool[math.random(#pool)] end
    t[k] = val(d)
  end
  return t
end
FUZZ = gen(0)
)LUA";

// _sv-like tables for the timing
static const char* kTiming = R"LUA(
local function words(n) local s = "" for i = 1, n do s = s .. string.char(97 + (i * 7) % 26) end return s end
SMALL = { entity_id = 1234, name = "stonehearth:foo", value = 12.5, flags = { a = true, b = false }, list = { 1, 2, 3, 4, 5 } }
MEDIUM = {}
for i = 1, 20 do MEDIUM[words(6 + i % 9) .. i] = (i % 3 == 0) and words(12 + i % 20) or i * 1.25 end
MEDIUM.items = {} for i = 1, 15 do MEDIUM.items[i] = { id = i, uri = "stonehearth:item_" .. words(10), count = i } end
MEDIUM.state = { phase = "idle", since = 12345.5, target = { x = 1, y = 2, z = 3 } }
LARGE = {}
for i = 1, 300 do LARGE["subject_" .. i] = { score = i * 0.5, seen = i * 100, name = words(8 + i % 12), tags = { "a", "b" } } end
META = { tasks = {}, walls = {}, state = { phase = "run", n = 3 } }
for i = 1, 12 do META.tasks[i] = uinst(CTRL, { __saved_variables = newud() }) end
for i = 1, 6 do META.walls[i] = rinst(DATA, { id = i, p1 = { x = i, y = 0, z = 2 }, p2 = { x = i + 4, y = 0, z = 2 }, brush = words(14) }) end
)LUA";

static double time_encode(bool stock, const char* global, int flags, int iters) {
    GlobalObj o(g_L, global);
    Marsh m{ g_store, flags, 0 };
    LARGE_INTEGER f, t0, t1; QueryPerformanceFrequency(&f);
    double best = 1e30;
    for (int rep = 0; rep < 5; rep++) {
        QueryPerformanceCounter(&t0);
        for (int i = 0; i < iters; i++) {
            alignas(16) uint8_t value[lenc::VALUE_SIZE + 8];
            lenc::f_valctor(value);
            if (stock) ((void (*)(void*, lenc::LbObj*, void*))(E + lenc::kRvaEncode))(&m, &o.h, value);
            else lenc::encode_fast(&m, &o.h, value, lenc::g_srv);
            lenc::f_valdtor(value, 0);
        }
        QueryPerformanceCounter(&t1);
        const double us = (double)(t1.QuadPart - t0.QuadPart) * 1e6 / (double)f.QuadPart / iters;
        if (us < best) best = us;
    }
    return best;
}

// a crash: where (module + offset), then the stack's values that point into code
static void where(char* out, size_t cap, uint64_t a) {
    MEMORY_BASIC_INFORMATION mbi{};
    VirtualQuery((void*)a, &mbi, sizeof mbi);
    char name[MAX_PATH] = "?";
    if (mbi.AllocationBase) GetModuleFileNameA((HMODULE)mbi.AllocationBase, name, MAX_PATH);
    const char* base = strrchr(name, '\\');
    snprintf(out, cap, "%s+0x%llX", base ? base + 1 : name, (unsigned long long)(a - (uint64_t)mbi.AllocationBase));
}
static LONG CALLBACK crash_handler(EXCEPTION_POINTERS* ep) {
    const DWORD code = ep->ExceptionRecord->ExceptionCode;
    if (code != EXCEPTION_ACCESS_VIOLATION && code != EXCEPTION_ILLEGAL_INSTRUCTION && code != 0xC0000374 && code != EXCEPTION_STACK_OVERFLOW)
        return EXCEPTION_CONTINUE_SEARCH;
    char w[300];
    where(w, sizeof w, (uint64_t)ep->ExceptionRecord->ExceptionAddress);
    printf("CRASH 0x%08lX at %s (access %llu to 0x%llX)\n", code, w, (unsigned long long)ep->ExceptionRecord->ExceptionInformation[0],
           (unsigned long long)ep->ExceptionRecord->ExceptionInformation[1]);
    const uint64_t* sp = (const uint64_t*)ep->ContextRecord->Rsp;
    int shown = 0;
    for (int i = 0; i < 2048 && shown < 24; i++) {
        const uint64_t v = sp[i];
        MEMORY_BASIC_INFORMATION mbi{};
        if (!VirtualQuery((void*)v, &mbi, sizeof mbi) || mbi.State != MEM_COMMIT ||
            !(mbi.Protect & (PAGE_EXECUTE_READ | PAGE_EXECUTE | PAGE_EXECUTE_READWRITE | PAGE_EXECUTE_WRITECOPY))) continue;
        where(w, sizeof w, v);
        printf("  [rsp+0x%X] %s\n", i * 8, w);
        shown++;
    }
    fflush(stdout);
    ExitProcess(3);
}

int main(int argc, char** argv) {
    setvbuf(stdout, nullptr, _IONBF, 0);
    AddVectoredExceptionHandler(1, crash_handler);
    g_trace = getenv("LENC_TRACE") != nullptr;
    if (getenv("LENC_QUICK")) g_quick = 100;
    if (argc < 3) { printf("usage: lua_encode_test.exe <stonehearthd.dll> <lua-5.1.5.dll>\n"); return 2; }
    HMODULE lua = LoadLibraryA(argv[2]);
    if (!lua || !load_test_api(lua)) { printf("cannot load %s\n", argv[2]); return 2; }
    wchar_t wpath[MAX_PATH]; MultiByteToWideChar(CP_UTF8, 0, argv[1], -1, wpath, MAX_PATH);
    HMODULE eng = LoadLibraryExW(wpath, nullptr, DONT_RESOLVE_DLL_REFERENCES);
    if (!eng) { printf("cannot map %s (%lu)\n", argv[1], GetLastError()); return 2; }
    E = (uint8_t*)eng;

    // install on the real image: checks pass; a changed byte in a callee / a field store / the extension number -> off
    {
        static volatile DWORD tid = GetCurrentThreadId();
        CHECK(lenc::install(eng, lua, 1, &tid) && lenc::g_orig == (lenc::encode_t)(E + lenc::kRvaEncode), "install: ON on the real image");
        const uint32_t probes[] = { lenc::kFn[lenc::F_CONVERT].rva + 3, lenc::kFn[lenc::F_RESERVE].rva + 2, lenc::kCode[1].rva + 8,
                                    lenc::kCode[10].rva + 3, lenc::kRvaExtNumber, lenc::kRvaEncode + 1 };
        for (uint32_t p : probes) {
            uint8_t b = E[p] ^ 1; poke(p, &b, 1);
            g_log.clear(); lenc::g_mode = 0; lenc::g_orig = nullptr;
            const bool on = lenc::install(eng, lua, 1, &tid);
            CHECK(!on && !lenc::g_mode && !g_log.empty() && g_log.back().find("NOT applied") != std::string::npos,
                  "install: a changed byte at 0x%X turns it off (%s)", p, g_log.empty() ? "" : g_log.back().c_str());
            b ^= 1; poke(p, &b, 1);
        }
        g_log.clear();
        CHECK(lenc::install(eng, lua, 1, &tid), "install: ON again");
        void* slot = (void*)0x1234;                    // chained behind another detour's slot
        CHECK(lenc::install(eng, lua, 2, &tid, &slot) && slot == (void*)lenc::hk_encode && lenc::g_orig == (lenc::encode_t)0x1234,
              "install: behind gap_probe's slot");
        lenc::install(eng, lua, 1, &tid);
    }
    printf("install ok\n");

    int luaImports = 0;
    const int missing = resolve_imports(eng, lua, &luaImports);
    if (missing) { printf("cannot resolve %d engine imports\n", missing); return 2; }
    *(HANDLE*)(E + kRvaHeap) = GetProcessHeap();
    if (!setup_tls()) return 2;
    *(int32_t*)(E + kRvaSccLuaObject) = 0; *(int32_t*)(E + kRvaSccValue) = 0;
    ((void* (*)(void*))(E + kRvaLuaObjCtor))(E + kRvaLuaObjDefault);
    CHECK(*(int32_t*)(E + kRvaLogLevel) == 0, "log level 0");
    // stock's throw (std::logic_error text through a stream) takes std::_Lockit locks: the C++ library's critical
    // sections (_Lockit 0xF3088: kind 0 -> 0x2624D90, kinds 1-7 -> the array 0x2623A70, 0x28 each), made by static
    // constructors that never ran here
    for (uint32_t rva = 0x2623A70; rva < 0x2623A70 + 8 * 0x28; rva += 0x28)
        if (!*(uint64_t*)(E + rva)) InitializeCriticalSection((CRITICAL_SECTION*)(E + rva));
    if (!*(uint64_t*)(E + 0x2624D90)) InitializeCriticalSection((CRITICAL_SECTION*)(E + 0x2624D90));
    { uint8_t jmp[14] = { 0xFF, 0x25, 0, 0, 0, 0 }; void* to = (void*)ud_standin; memcpy(jmp + 6, &to, 8); poke(kRvaUdConv, jmp, 14); }
    printf("engine image: %d lua-5.1.5.dll imports resolved\n", luaImports);

    lua_State* L = luaL_newstate();
    luaL_openlibs(L);
    g_L = L;
    *(lua_State**)(g_store + 0x30) = L;
    lua_pushcclosure(L, c_newud, 0); lua_setfield(L, GLOB, "newud");
    if (!run_lua(L, kSetup)) return 2;

    // A-D: every case, both marshaller modes and from a coroutine; with lua_encode_meta off, then on
    std::vector<std::string> names;
    {
        lua_getfield(L, GLOB, "CASES");
        const int n = (int)lua_objlen(L, -1);
        for (int i = 1; i <= n; i++) { lua_rawgeti(L, -1, i); names.push_back(lua_tolstring(L, -1, nullptr)); lua_settop(L, -2); }
        lua_settop(L, -2);
        lua_State* co = lua_newthread(L); lua_setfield(L, GLOB, "CO");
        for (int meta = 0; meta <= 1; meta++) {
            lenc::g_meta = meta != 0;
            const lenc::Stats s0 = lenc::g_srv;
            for (auto& nm : names) {
                std::string g = "C_" + nm, c = nm + (meta ? " [meta]" : "");
                compare_case(c.c_str(), L, g.c_str(), 2);
                compare_case(c.c_str(), L, g.c_str(), 0);
            }
            // the same cases from a coroutine's stack (a luabind object made on a thread: thread ref)
            for (auto& nm : names) { std::string g = "C_" + nm; compare_case((nm + (meta ? "@thread [meta]" : "@thread")).c_str(), co, g.c_str(), 2); }
            printf("A-D (lua_encode_meta %d): %zu cases x 3 compared\n", meta, names.size());
            // the delegation / resolve counters saw each reason
            const lenc::Stats& s = lenc::g_srv;
            uint64_t d[lenc::D_N], r[lenc::R_N];
            for (int i = 0; i < lenc::D_N; i++) d[i] = s.del[i] - s0.del[i];
            for (int i = 0; i < lenc::R_N; i++) r[i] = s.res[i] - s0.res[i];
            if (!meta) {
                CHECK(d[lenc::D_METATABLE] > 0 && d[lenc::D_RAWTYPE] > 0 && d[lenc::D_RAWSV] > 0 && r[lenc::R_META] + r[lenc::R_RAW] == 0,
                      "meta off: delegations counted (meta %llu, type %llu, sv %llu), nothing resolved", (unsigned long long)d[lenc::D_METATABLE],
                      (unsigned long long)d[lenc::D_RAWTYPE], (unsigned long long)d[lenc::D_RAWSV]);
                CHECK(s.visitedLua > 0 && s.userdata > 0 && s.skippedUnderscore > 0 && s.skippedUdKey > 0 && s.sharedRefs > 0,
                      "lua visited %llu, userdata %llu, '_' skips %llu, userdata keys %llu, shared %llu", (unsigned long long)s.visitedLua,
                      (unsigned long long)s.userdata, (unsigned long long)s.skippedUnderscore, (unsigned long long)s.skippedUdKey,
                      (unsigned long long)s.sharedRefs);
            } else {
                CHECK(d[lenc::D_METATABLE] == 0 && d[lenc::D_RAWTYPE] == 0 && d[lenc::D_RAWSV] == 0,
                      "meta on: no plain metatable / raw-key delegations (%llu, %llu, %llu)", (unsigned long long)d[lenc::D_METATABLE],
                      (unsigned long long)d[lenc::D_RAWTYPE], (unsigned long long)d[lenc::D_RAWSV]);
                CHECK(d[lenc::D_MT_FUNCTION] > 0 && d[lenc::D_MT_OTHER] > 0 && d[lenc::D_OBJECT_NOSV] > 0,
                      "meta on: delegated for a function __index %llu, other __index / long chain %llu, object without sv %llu",
                      (unsigned long long)d[lenc::D_MT_FUNCTION], (unsigned long long)d[lenc::D_MT_OTHER], (unsigned long long)d[lenc::D_OBJECT_NOSV]);
                bool all = true;
                for (int i = 0; i < lenc::R_N; i++) all = all && r[i] > 0;
                CHECK(all, "meta on: resolved: metatable %llu, raw keys %llu, -> userdata %llu, -> table %llu, -> other %llu, self %llu, hops %llu",
                      (unsigned long long)r[lenc::R_META], (unsigned long long)r[lenc::R_RAW], (unsigned long long)r[lenc::R_TO_USERDATA],
                      (unsigned long long)r[lenc::R_TO_TABLE], (unsigned long long)r[lenc::R_TO_OTHER], (unsigned long long)r[lenc::R_SELF],
                      (unsigned long long)r[lenc::R_HOPS]);
            }
        }
        lenc::g_meta = false;
    }
    // E: an exception from a userdata conversion (the stand-in throws for one userdata, as a failing engine conversion
    // would) through our frames: it passes, the conversions before it are the start of stock's sequence, the Lua stack
    // top is kept, no registry refs are left behind (the registry does not grow over 400 throwing encodes), also after
    // a delegation (the Lua visited table exists) and with many anchored tables. Only ours runs with the throw: an
    // exception through the engine's own frames needs its CRT start-up (frame handler state), which never ran here; the
    // same holds for light userdata / threads, which ours hands to stock's convert (it throws std::logic_error).
    {
        run_lua(L, "POISON = newud()\n"
                   "C_throw = { a = 1, b = { c = POISON }, d = 2 }\n"
                   "C_throw_late = { t1 = {1}, t2 = {2}, t3 = { {3}, {4}, {5} }, list = { newud(), newud(), POISON, newud() } }\n"
                   "C_throw_key = { [{ k = POISON }] = 1 }\n"
                   "C_throw_after_delegation = { setmetatable({ x = 1 }, { __index = counted_index }), { y = 2 }, { POISON } }\n"
                   "C_throw_in_meta = { a = rinst(DATA, { u = newud() }), d = rinst(DATA, { x = { POISON } }) }\n"
                   "C_throw_ctrl = { a = uinst(CTRL, { __saved_variables = newud() }), c = uinst(CTRL, { __saved_variables = POISON }) }\n");
        lua_getfield(L, GLOB, "POISON"); void* poison = lua_touserdata(L, -1); lua_settop(L, -2);
        // (the last two only with lua_encode_meta: off, stock's convert would throw through the engine's frames)
        const char* gl[] = { "C_throw", "C_throw_late", "C_throw_key", "C_throw_after_delegation", "C_throw_in_meta", "C_throw_ctrl" };
        for (int meta = 0; meta <= 1; meta++)
        for (int gi = 0; gi < (meta ? 6 : 4); gi++) for (int fl = 0; fl <= 2; fl += 2) {
            const char* g = gl[gi];
            lenc::g_meta = meta != 0;
            GlobalObj o(L, g);
            g_poison = nullptr;
            const Result s = run_one(true, &o.h, fl);  // stock, no throw: the full sequence
            g_poison = poison;
            const Result r = run_one(false, &o.h, fl);
            g_poison = nullptr;
            const uintptr_t last = (uintptr_t)poison ^ ((uintptr_t)fl << 60);
            CHECK(r.threw && r.topDelta == 0, "E %s (flags %d): ours throws, stack top kept (%d, %+d)", g, fl, r.threw, r.topDelta);
            CHECK(!r.ud.empty() && r.ud.back() == last && r.ud.size() <= s.ud.size() &&
                  std::equal(r.ud.begin(), r.ud.end(), s.ud.begin()), "E %s (flags %d): the conversions before the throw = stock's first %zu",
                  g, fl, r.ud.size());
            g_cases++;
        }
        const size_t reg0 = lua_objlen(L, REG);
        g_poison = poison;
        lenc::g_meta = true;                           // (all six: ours resolves the class-likes)
        for (int i = 0; i < 600; i++) {
            GlobalObj o(L, gl[i % 6]);
            const Result r = run_one(false, &o.h, (i & 1) ? 2 : 0);
            if (!r.threw || r.topDelta) { CHECK(false, "E: throwing encode %d (%d, %+d)", i, r.threw, r.topDelta); break; }
        }
        lenc::g_meta = false;
        g_poison = nullptr;
        lua_gc(L, 2, 0);
        const size_t reg1 = lua_objlen(L, REG);
        CHECK(reg1 <= reg0 + 8, "E: registry refs released after the throws (%zu -> %zu)", reg0, reg1);
        CHECK(lua_gettop(L) == 0, "E: stack empty after the exceptions (%d)", lua_gettop(L));
        // and the encoder still works after them
        compare_case("hash after E", L, "C_hash", 2);
        compare_case("cycle after E", L, "C_cycle", 0);
        printf("E ok\n");
    }
    // F: fuzz
    {
        int nF = 0;
        for (int seed = 1; seed <= 400; seed++) {
            if (luaL_loadstring(L, kFuzz)) { printf("fuzz load error\n"); return 2; }
            lua_pushinteger(L, seed);
            if (lua_pcall(L, 1, 0, 0)) { printf("fuzz error: %s\n", lua_tolstring(L, -1, nullptr)); return 2; }
            char nm[48];
            const int f0 = g_fail;
            for (int meta = 0; meta <= 1; meta++) {    // the same value: lua_encode_meta off, then on
                lenc::g_meta = meta != 0;
                snprintf(nm, sizeof nm, meta ? "fuzz %d [meta]" : "fuzz %d", seed);
                compare_case(nm, L, "FUZZ", 2);
                compare_case(nm, L, "FUZZ", 0);
            }
            lenc::g_meta = false;
            nF++;
            if (g_fail > f0 + 10) break;
        }
        printf("F: %d fuzz values x 2 x 2 compared\n", nF);
    }
    // G: verify mode through the hook
    {
        lenc::g_mode = 2; lenc::g_orig = (lenc::encode_t)(E + lenc::kRvaEncode);
        lenc::g_meta = true;
        const uint64_t v0 = lenc::g_srv.verified, m0 = lenc::g_srv.mismatch;
        const char* gl[] = { "C_hash", "C_cycle", "C_instance_tbl", "C_shared_into_delegated", "C_ctrl_ud", "C_meta_shared" };
        for (const char* g : gl) for (int fl = 0; fl <= 2; fl += 2) {
            GlobalObj o(L, g);
            Marsh m{ g_store, fl, 0 };
            alignas(16) uint8_t value[lenc::VALUE_SIZE + 8];
            lenc::f_valctor(value);
            lenc::hk_encode((uint64_t)&m, (uint64_t)&o.h, (uint64_t)value, 0);
            // `value` holds stock's tree: the same bytes as a plain stock run
            void* root = lenc::f_mutext(value + 8, lenc::kExtNumber, 11, lenc::f_objdefault(), nullptr);
            std::vector<uint8_t> got; lenc::serialize(root, got);
            const Result ref = run_one(true, &o.h, fl);
            CHECK(got == ref.bytes, "G: verify mode returns stock's tree (%s, flags %d)", g, fl);
            lenc::f_valdtor(value, 0);
        }
        CHECK(lenc::g_srv.verified - v0 == 12 && lenc::g_srv.mismatch == m0, "G: 12 verified, 0 mismatches (%llu, %llu)",
              (unsigned long long)(lenc::g_srv.verified - v0), (unsigned long long)(lenc::g_srv.mismatch - m0));
        // a different tree is reported
        {
            GlobalObj a(L, "C_hash"), b(L, "C_array");
            Marsh m{ g_store, 2, 0 };
            alignas(16) uint8_t va[lenc::VALUE_SIZE + 8], vb[lenc::VALUE_SIZE + 8];
            lenc::f_valctor(va); lenc::f_valctor(vb);
            lenc::encode_fast(&m, &a.h, va, lenc::g_srv); lenc::encode_fast(&m, &b.h, vb, lenc::g_srv);
            g_log.clear();
            lenc::compare(lenc::f_mutext(va + 8, 206, 11, lenc::f_objdefault(), nullptr), lenc::f_mutext(vb + 8, 206, 11, lenc::f_objdefault(), nullptr), lenc::g_srv);
            CHECK(lenc::g_srv.mismatch == m0 + 1 && !g_log.empty() && g_log.back().find("VERIFY MISMATCH") != std::string::npos,
                  "G: a different tree is a mismatch (%s)", g_log.empty() ? "" : g_log.back().c_str());
            lenc::f_valdtor(va, 0); lenc::f_valdtor(vb, 0);
        }
        // mode 1 through the hook = stock's bytes
        lenc::g_mode = 1;
        {
            GlobalObj o(L, "C_cycle");
            Marsh m{ g_store, 2, 0 };
            alignas(16) uint8_t value[lenc::VALUE_SIZE + 8];
            lenc::f_valctor(value);
            lenc::hk_encode((uint64_t)&m, (uint64_t)&o.h, (uint64_t)value, 0);
            std::vector<uint8_t> got; lenc::serialize(lenc::f_mutext(value + 8, 206, 11, lenc::f_objdefault(), nullptr), got);
            CHECK(got == run_one(true, &o.h, 2).bytes, "G: mode 1 through the hook = stock's bytes");
            lenc::f_valdtor(value, 0);
        }
        lenc::g_meta = false;
        printf("G ok\n");
    }
    // T: timing (META: an _sv-like table with controller references and class data objects; ours with
    // lua_encode_meta off = those delegated, on = resolved here)
    {
        run_lua(L, kTiming);
        const char* gl[] = { "SMALL", "MEDIUM", "LARGE", "META" };
        const int iters[] = { 20000 / g_quick, 4000 / g_quick, 200 / g_quick, 2000 / g_quick };
        for (int i = 0; i < 4; i++) {
            compare_case(gl[i], L, gl[i], 2);
            lenc::g_meta = true; compare_case(gl[i], L, gl[i], 2);
            lenc::g_meta = false;
            const double s = time_encode(true, gl[i], 2, iters[i]), o = time_encode(false, gl[i], 2, iters[i]);
            lenc::g_meta = true;
            const double om = time_encode(false, gl[i], 2, iters[i]);
            lenc::g_meta = false;
            printf("T: %-6s stock %8.2f us, ours %8.2f us (%.2fx), ours + lua_encode_meta %8.2f us (%.2fx) per encode\n",
                   gl[i], s, o, s / o, om, s / om);
        }
    }
    // S: the streaming save (lua::DataObject::SaveValue 0xE24630, mode 2, dirty, the cache dropped after it). Stock:
    // Value::Clear(cache) 0x6EC2E0, encode into the cache, out.CopyFrom(cache) 0x6EDEA0, then the drop (dtor + ctor).
    // Direct (dobj_encode_direct): Value::Clear(out), encode into out. `out` is ONE Value reused for every object (as
    // the streamer's reused Update), so the direct encode runs on whatever cleared tree the last object left: the bytes
    // must still equal stock's, case after case. Then the time of both (with our encoder, and stock's whole path).
    {
        typedef void (*vclear_t)(void*); typedef void (*vcopy_t)(void*, void*);
        const vclear_t vclear = (vclear_t)(E + lenc::kRvaValueClear);
        const vcopy_t vcopy = (vcopy_t)(E + lenc::kRvaValueCopyFrom);
        alignas(16) static uint8_t outS[lenc::VALUE_SIZE + 8], outD[lenc::VALUE_SIZE + 8];
        lenc::f_valctor(outS); lenc::f_valctor(outD);
        auto stock_path = [&](lenc::LbObj* o, int fl, bool stockEnc) {
            alignas(16) uint8_t cache[lenc::VALUE_SIZE + 8];
            lenc::f_valctor(cache);
            vclear(cache);
            Marsh m{ g_store, fl, 0 };
            if (stockEnc) ((void (*)(void*, lenc::LbObj*, void*))(E + lenc::kRvaEncode))(&m, o, cache);
            else lenc::encode_fast(&m, o, cache, lenc::g_srv);
            vcopy(outS, cache);
            lenc::f_valdtor(cache, 0);
            lenc::f_valctor(cache);                    // the drop's re-construction (dobj_cache_drop=2)
            lenc::f_valdtor(cache, 0);
        };
        auto direct = [&](lenc::LbObj* o, int fl) {
            vclear(outD);
            Marsh m{ g_store, fl, 0 };
            lenc::encode_fast(&m, o, outD, lenc::g_srv);
        };
        auto bytes_of = [&](uint8_t* v) { std::vector<uint8_t> b; lenc::serialize(lenc::f_mutext(v + 8, 206, 11, lenc::f_objdefault(), nullptr), b); return b; };
        int nS = 0;
        lenc::g_meta = true;                           // (ours with lua_encode_meta; A-D / F ran both)
        std::vector<std::string> order;
        for (auto& nm : names) order.push_back("C_" + nm);
        order.push_back("LARGE"); order.push_back("SMALL"); order.push_back("MEDIUM"); order.push_back("C_empty_table"); order.push_back("LARGE");
        for (int pass = 0; pass < 2; pass++)
            for (size_t k = 0; k < order.size(); k++) {
                const std::string& g = order[pass ? order.size() - 1 - k : k];   // the second pass in reverse: other leftovers
                GlobalObj o(L, g.c_str());
                const int fl = (k & 1) ? 0 : 2;
                stock_path(&o.h, fl, true);
                direct(&o.h, fl);
                const std::vector<uint8_t> a = bytes_of(outS), b = bytes_of(outD);
                CHECK(a == b, "S: %s (flags %d, pass %d): direct into the reused Value = stock's path (%zu / %zu bytes)", g.c_str(), fl, pass, a.size(), b.size());
                nS++; g_cases++;
            }
        for (int seed = 1; seed <= 150; seed++) {      // fuzz values one after another into the same Value
            luaL_loadstring(L, kFuzz); lua_pushinteger(L, seed * 7919);
            if (lua_pcall(L, 1, 0, 0)) { printf("fuzz error\n"); return 2; }
            GlobalObj o(L, "FUZZ");
            stock_path(&o.h, 2, true); direct(&o.h, 2);
            CHECK(bytes_of(outS) == bytes_of(outD), "S: fuzz %d: direct = stock's path", seed);
            nS++; g_cases++;
        }
        printf("S: %d saves compared (one reused Value)\n", nS);
        const char* gl[] = { "SMALL", "MEDIUM", "LARGE" };
        const int iters[] = { 20000 / g_quick, 4000 / g_quick, 200 / g_quick };
        for (int i = 0; i < 3; i++) {
            GlobalObj o(L, gl[i]);
            LARGE_INTEGER f, t0, t1; QueryPerformanceFrequency(&f);
            double best[3] = { 1e30, 1e30, 1e30 };
            for (int rep = 0; rep < 5; rep++)
                for (int way = 0; way < 3; way++) {
                    QueryPerformanceCounter(&t0);
                    for (int it = 0; it < iters[i]; it++) {
                        if (way == 0) stock_path(&o.h, 2, true);
                        else if (way == 1) stock_path(&o.h, 2, false);
                        else direct(&o.h, 2);
                    }
                    QueryPerformanceCounter(&t1);
                    const double us = (double)(t1.QuadPart - t0.QuadPart) * 1e6 / (double)f.QuadPart / iters[i];
                    if (us < best[way]) best[way] = us;
                }
            printf("S: %-6s save: stock %8.2f us, stock path + our encode %8.2f us, direct + our encode %8.2f us (%.2fx / %.2fx)\n",
                   gl[i], best[0], best[1], best[2], best[0] / best[1], best[0] / best[2]);
        }
        lenc::f_valdtor(outS, 0); lenc::f_valdtor(outD, 0);
        lenc::g_meta = false;
    }
    // D: dobj_encode_direct against the engine's own lua::DataObject::SaveValue 0xE24630 (mode 2). A DataObject made
    // here (luabind object +0, cache Value +0x60, dirty +0x98), the marshaller's store (+0x30 = L), and two
    // LuaDataObject messages (has-bits +0x10, object +0x20) that are reused for every save (the streamer's reused
    // Update: its object has-bit cleared, the Value kept). Stock: SaveValue, then hk_dobj_save's drop. Direct:
    // lenc::direct_save, then the same drop. The host check 0xC60CC0 is a stand-in (it needs the game's script host).
    {
        // install: on for the real image; a changed byte in the mode-2 path / a callee -> off
        {
            const uint32_t probes[] = { lenc::kRvaSaveMode2 + 0x33, lenc::kRvaSaveHostCheck + 2, lenc::kRvaMutableObject + 16,
                                        lenc::kRvaValueClear + 3, lenc::kRvaHostCheck + 1 };
            for (uint32_t p : probes) {
                uint8_t b = E[p] ^ 1; poke(p, &b, 1);
                g_log.clear(); lenc::g_ddMode = 0;
                const bool on = lenc::direct_install(eng, 1);
                CHECK(!on && !lenc::g_ddMode && !g_log.empty() && g_log.back().find("NOT applied") != std::string::npos,
                      "D: install: a changed byte at 0x%X turns it off (%s)", p, g_log.empty() ? "" : g_log.back().c_str());
                b ^= 1; poke(p, &b, 1);
            }
            CHECK(lenc::direct_install(eng, 1) && lenc::g_ddMode == 1, "D: install: ON on the real image");
        }
        { uint8_t jmp[14] = { 0xFF, 0x25, 0, 0, 0, 0 }; void* to = (void*)host_standin; memcpy(jmp + 6, &to, 8); poke(lenc::kRvaHostCheck, jmp, 14); }
        typedef void (*save_t)(void* self, void* store, uint64_t mode, void* out);
        const save_t save = (save_t)(E + 0xE24630);
        struct FakeDobj {
            alignas(16) uint8_t b[0xC0];
            FakeDobj(lua_State* L, const char* g) {
                memset(b, 0, sizeof b);
                lua_getfield(L, GLOB, g); lenc::f_hctor((lenc::LbObj*)b, L, -1); lua_settop(L, -2);
                lenc::f_valctor(b + 0x60); b[0x98] = 1;
            }
            ~FakeDobj() { lenc::f_valdtor(b + 0x60, 0); lenc::f_hdtor((lenc::LbObj*)b); }
            void drop() { lenc::f_valdtor(b + 0x60, 0); lenc::f_valctor(b + 0x60); b[0x98] = 1; }   // hk_dobj_save's drop
        };
        alignas(16) static uint8_t outA[0x40], outB[0x40];
        auto obj_bytes = [&](uint8_t* out) {
            std::vector<uint8_t> b;
            uint8_t* v = *(uint8_t**)(out + 0x20);
            if (v && (*(uint32_t*)(out + 0x10) & 2)) lenc::serialize(lenc::f_mutext(v + 8, 206, 11, lenc::f_objdefault(), nullptr), b);
            return b;
        };
        auto stock_save = [&](FakeDobj& d, uint8_t* out) {
            *(uint32_t*)(out + 0x10) &= ~2u;           // the reused message: no object (the Value stays)
            save(d.b, g_store, 2, out);
            d.drop();
        };
        auto direct_save = [&](FakeDobj& d, uint8_t* out) {
            *(uint32_t*)(out + 0x10) &= ~2u;
            const bool ok = lenc::direct_save(d.b, g_store, out);
            const bool cacheUntouched = d.b[0x98] == 1;
            d.drop();
            return ok && cacheUntouched;
        };
        std::vector<std::string> order;
        for (auto& nm : names) order.push_back("C_" + nm);
        order.push_back("LARGE"); order.push_back("SMALL"); order.push_back("MEDIUM"); order.push_back("C_empty_table"); order.push_back("LARGE");
        std::vector<std::vector<uint8_t>> ref;         // stock SaveValue + stock's encoder, per save in order
        auto run_all = [&](const char* what, bool keepRef) {
            int n = 0;
            for (int pass = 0; pass < 2; pass++)
                for (size_t k = 0; k < order.size(); k++) {
                    const std::string& g = order[pass ? order.size() - 1 - k : k];
                    FakeDobj d(L, g.c_str());
                    g_hostCalls = 0;
                    stock_save(d, outA);
                    const int hostStock = g_hostCalls;
                    g_hostCalls = 0;
                    const bool ok = direct_save(d, outB);
                    const std::vector<uint8_t> a = obj_bytes(outA), b = obj_bytes(outB);
                    CHECK(ok && g_hostCalls == 1 && hostStock == 1 && g_hostL == L, "D %s: %s: direct done, cache untouched, one host check each (%d, %d / %d)",
                          what, g.c_str(), ok, hostStock, g_hostCalls);
                    CHECK(!a.empty() && a == b, "D %s: %s (pass %d): direct = SaveValue's (%zu / %zu bytes)", what, g.c_str(), pass, a.size(), b.size());
                    if (keepRef) ref.push_back(a);
                    else CHECK(n < (int)ref.size() && ref[(size_t)n] == b, "D %s: %s: = stock SaveValue with stock's encoder", what, g.c_str());
                    n++; g_cases++;
                }
            for (int seed = 1; seed <= 100; seed++) {
                luaL_loadstring(L, kFuzz); lua_pushinteger(L, seed * 104729);
                if (lua_pcall(L, 1, 0, 0)) { printf("fuzz error\n"); return; }
                FakeDobj d(L, "FUZZ");
                stock_save(d, outA);
                const bool ok = direct_save(d, outB);
                const std::vector<uint8_t> a = obj_bytes(outA), b = obj_bytes(outB);
                CHECK(ok && a == b, "D %s: fuzz %d: direct = SaveValue's", what, seed);
                // (no comparison with the first run here: a fuzz value made again has other table / userdata keys, so another next order)
                n++; g_cases++;
            }
            printf("D %s: %d saves compared\n", what, n);
        };
        run_all("stock encoder", true);
        // fallbacks: out already has an object; the host check fails; an exception in the encode
        {
            FakeDobj d(L, "C_hash");
            const uint64_t h0 = lenc::g_dd.hasObject, f0 = lenc::g_dd.hostFail, x0 = lenc::g_dd.exceptions;
            stock_save(d, outB);                       // out now has an object
            g_hostCalls = 0;
            CHECK(!lenc::direct_save(d.b, g_store, outB) && lenc::g_dd.hasObject == h0 + 1 && g_hostCalls == 0, "D: out with an object -> stock's");
            *(uint32_t*)(outB + 0x10) &= ~2u;
            g_hostOk = 0;
            CHECK(!lenc::direct_save(d.b, g_store, outB) && lenc::g_dd.hostFail == f0 + 1 && !(*(uint32_t*)(outB + 0x10) & 2),
                  "D: a failing host check -> stock's (out untouched)");
            g_hostOk = 1;
            (void)x0;
        }
        // verify mode: stock's path into out, then direct_check (a scratch Value reused across saves)
        {
            const uint64_t v0 = lenc::g_dd.verified, m0 = lenc::g_dd.mismatch;
            for (size_t k = 0; k < order.size(); k++) {
                FakeDobj d(L, order[k].c_str());
                stock_save(d, outA);
                lenc::direct_check(d.b, g_store, outA);
            }
            CHECK(lenc::g_dd.verified - v0 == order.size() && lenc::g_dd.mismatch == m0, "D: verify: %llu checked, %llu mismatches",
                  (unsigned long long)(lenc::g_dd.verified - v0), (unsigned long long)(lenc::g_dd.mismatch - m0));
        }
        // with our encoder: 0x7C85E0 -> lenc::hk_encode (mode 1), for SaveValue and the direct path alike
        uint8_t saved[14]; memcpy(saved, E + lenc::kRvaEncode, 14);
        { uint8_t jmp[14] = { 0xFF, 0x25, 0, 0, 0, 0 }; void* to = (void*)lenc::hk_encode; memcpy(jmp + 6, &to, 8); poke(lenc::kRvaEncode, jmp, 14); }
        lenc::g_mode = 1;
        const uint64_t fast0 = lenc::g_srv.fast;
        run_all("our encoder", false);
        lenc::g_meta = true;
        run_all("our encoder + lua_encode_meta", false);
        lenc::g_meta = false;
        CHECK(lenc::g_srv.fast > fast0, "D: our encoder ran (%llu)", (unsigned long long)(lenc::g_srv.fast - fast0));
        // an exception in the direct encode (thrown by the userdata stand-in inside our encoder: no engine frames between,
        // see E) passes, and out's object has-bit is taken back
        {
            const uint64_t x0 = lenc::g_dd.exceptions;
            lua_getfield(L, GLOB, "POISON"); g_poison = lua_touserdata(L, -1); lua_settop(L, -2);
            FakeDobj p(L, "C_throw_late");
            *(uint32_t*)(outB + 0x10) &= ~2u;
            bool threw = false;
            try { lenc::direct_save(p.b, g_store, outB); } catch (...) { threw = true; }
            g_poison = nullptr;
            CHECK(threw && lenc::g_dd.exceptions == x0 + 1 && !(*(uint32_t*)(outB + 0x10) & 2) && lua_gettop(L) == 0 && p.b[0x98] == 1,
                  "D: an exception in the encode passes, out's object has-bit taken back (%d, %d)", threw, lua_gettop(L));
            p.drop();
            FakeDobj d(L, "C_hash");
            stock_save(d, outA);
            CHECK(direct_save(d, outB) && obj_bytes(outA) == obj_bytes(outB), "D: direct after the exception = SaveValue's");
        }
        // time: stock SaveValue + drop with stock's encoder / with ours, direct + drop with ours
        const char* gl[] = { "SMALL", "MEDIUM", "LARGE" };
        const int iters[] = { 20000 / g_quick, 4000 / g_quick, 200 / g_quick };
        double best[3][3];
        for (int i = 0; i < 3; i++) for (int w = 0; w < 3; w++) best[i][w] = 1e30;
        for (int way = 0; way < 3; way++) {
            if (way == 0) poke(lenc::kRvaEncode, saved, 14);
            else if (way == 1) { uint8_t jmp[14] = { 0xFF, 0x25, 0, 0, 0, 0 }; void* to = (void*)lenc::hk_encode; memcpy(jmp + 6, &to, 8); poke(lenc::kRvaEncode, jmp, 14); }
            for (int i = 0; i < 3; i++) {
                FakeDobj d(L, gl[i]);
                LARGE_INTEGER f, t0, t1; QueryPerformanceFrequency(&f);
                for (int rep = 0; rep < 5; rep++) {
                    QueryPerformanceCounter(&t0);
                    for (int it = 0; it < iters[i]; it++) { if (way < 2) stock_save(d, outA); else direct_save(d, outB); }
                    QueryPerformanceCounter(&t1);
                    const double us = (double)(t1.QuadPart - t0.QuadPart) * 1e6 / (double)f.QuadPart / iters[i];
                    if (us < best[i][way]) best[i][way] = us;
                }
            }
        }
        for (int i = 0; i < 3; i++)
            printf("D: %-6s streaming save: stock %8.2f us, + lua_encode_fast %8.2f us (%.2fx), + dobj_encode_direct %8.2f us (%.2fx)\n",
                   gl[i], best[i][0], best[i][1], best[i][0] / best[i][1], best[i][2], best[i][0] / best[i][2]);
        poke(lenc::kRvaEncode, saved, 14);
        lenc::g_mode = 0;
    }
    lua_close(L);
    ((void**)NtCurrentTeb())[0x58 / 8] = g_oldTlsArray;   // the loader frees its own array at thread exit
    printf("%d cases, %d checks, %d failures\n", g_cases, g_checks, g_fail);
    printf(g_fail ? "RESULT: FAIL\n" : "RESULT: PASS\n");
    return g_fail ? 1 : 0;
}
