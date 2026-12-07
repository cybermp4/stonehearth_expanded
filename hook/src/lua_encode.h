// lua_encode.h - lua_encode_fast (features.ini; 1.1 item 22, send path piece 1): an exact native replacement for the
// engine's Lua-data encoder 0x7C85E0, the function that turns a DataObject's Lua value (a DataStore's _sv table) into the
// Protocol::LuaObject tree. It runs for every changed DataStore in every client update (405 save, 4x: 181 calls and
// 4.37 ms per tick, 24 us each; gap_probe run 20261204_151903) and for every DataStore of a save (mode 1; save_time.md:
// ~85 % of SaveObject). Included by stonehearth_expanded.cpp after install_hook() / logf(); also by the offline test
// hook\test\lua_encode_test.cpp, which runs the engine's own encoder on the real image and compares.
//
// What stock does (decompile, stonehearthd.dll 1.1.0.949; RVAs; disassembly checked for every field store):
//   0x7C85E0(marshaller m = {Store* store, int flags}, luabind::object* value, Protocol::Value* out):
//     visited = a new Lua table (on store+0x30's lua_State); visited["n"] = 0;
//     root = out->MutableExtension(LuaObject, field 206)   (ExtensionSet 0x13C03F0, default instance 0x6FD290)
//     convert(m, value, root, root, &visited)               (0x7BE680)
//   convert 0x7BE680(m, v, LuaObject* o, root, visited): t = lua_type(v);
//     table: s = v["__type"] (lua_gettable: metamethods run); if s is the string "object" and v["__saved_variables"] is
//       nil -> an error log line, o.type = nil, done; then (every table) while v["__saved_variables"] is truthy:
//       v = it, and stop when v is no table (0x7BE4B0); t = lua_type(v)
//     then by t (has-bit, field): nil -> type 6; boolean -> type 1, bool +0x48 (8); number -> type 2, double +0x40 (4);
//       string -> type 3, string +0x30 (1) via 0x7CA290 (strlen: an embedded 0 ends it); table -> i = table(...),
//       type 4, int +0x4C (0x10); function -> type 7; userdata -> type 5, mutable Value +0x38 (2, 0x6FDC40) filled by
//       0x7C8980(m, v, value); light userdata / thread -> throws std::logic_error "unknown type N in LuaToProtobuf".
//       type: int +0x50, has-bit 0x20, always set first.
//   table 0x7C5E50(m, v, root, visited) -> index: visited[v] a number -> return it; else i = visited["n"];
//     visited[v] = i; visited["n"] = i + 1; t = root.tables.Add() (RepeatedPtrField at root+0x18, cleared elements
//     reused); in remote mode (m.flags & 2) a truthy v["__fields"] is iterated instead of v; for k, x in next order
//     (lua_next): remote mode skips string keys that start with '_' (but not "__classname", strcmp); userdata keys are
//     skipped (a log line); e = t.entries.Add() (+0x18); key = e.mutable_key (+0x18, has 1); convert(k);
//     value = e.mutable_value (+0x20, has 2); convert(x); return i.
//   Every Lua value is held in luabind objects (registry refs, ~6 luaL_ref / luaL_unref and ~15 Lua API calls per table
//   entry): that, not the protobuf work, is most of the 24 us.
//
// lua_encode_fast=1 walks the value with the plain Lua API on the value's own stack and builds the same tree with the
// engine's own protobuf code (constructors, RepeatedPtrFieldBase::Reserve, the string setter, mutable_userdata, the
// extension lookup) and the same inline field stores (offsets and has-bits above). Same order everywhere: tables are
// numbered in visit order, entries in lua_next order, the key before the value. Where stock can run Lua code or does
// anything unusual, the engine's own functions do that part, at the same point, with the same arguments:
//   - userdata: 0x7C8980 with a luabind object made by luabind's own handle ctor 0x1E3060 (as stock's);
//   - a table with a metatable (its "__type" / "__saved_variables" / "__fields" lookups can call __index), a table
//     with a raw "__type" or "__saved_variables", in remote mode a truthy raw "__fields" that is no table, light
//     userdata and threads (stock throws), a stack that cannot grow: "delegated" to stock's convert 0x7BE680 for that
//     value, with a real visited table (luabind object) holding every table numbered so far and "n" = the next
//     number; afterwards "n" says how many tables stock added. From the first delegation on, that Lua table is the
//     visited set (stock's own lookups and ours see the same).
// A plain table (no metatable) has no metamethods, so stock's gettable lookups on it are raw lookups without side
// effects: reading them raw (and in another order) is the same. Until the visited table exists, visited tables are
// kept in a pointer map and anchored by one registry ref each (stock's visited table anchors them; a table that Lua
// code drops during a userdata conversion can never be collected and its address reused while it is still numbered).
// What differs from stock: no luabind objects for plain values (registry free-list order and size, Lua allocations:
// GC timing only), no visited table unless a delegation needs it. Exceptions from engine code pass through; the Lua
// stack top, the refs and the visited object are restored / released on the way out (RAII), as stock's luabind objects
// do.
//
// lua_encode_meta=1 (with lua_encode_fast; item 22 follow-up, docs/send_path.md): a table with a metatable (class
// instances: controller references in an _sv -> their DataStore userdata, radiant.class data objects) or with a raw
// "__type" / "__saved_variables" is converted here too when stock's lookups on it run no code. Each of stock's
// v["__type"] / v["__saved_variables"] / v["__fields"] is made as Lua 5.1's luaV_gettable makes it (chain_get: a raw
// hit; else the metatable's __index: none -> nil, a table -> looked into the same way), and as soon as a lookup would
// call a function __index (or index something that is no table, or walk more than 32 tables) the whole value goes to
// stock's convert as before: nothing is numbered or written before that point, and the lookups before it ran no code,
// so stock then does exactly what it does without us. Then stock's steps (0x7BE680, saved_variables_or_self 0x7BE4B0):
// __type the string "object" (stock compares 7 bytes with "object\0" = strcmp) and __saved_variables nil -> stock's
// error path (delegated); follow __saved_variables while it is truthy and the value a table; the end value as stock's
// switch: a table is numbered and iterated (remote mode: its "__fields" looked up the same way), a userdata converted.
// lua_encode_meta=0: those tables are delegated (lua_encode_delegated_metatable / _raw_type / _raw_saved_variables).
//
// lua_encode_fast=2 (verify): stock's encoder fills `out` (used); ours fills a scratch Protocol::Value; both LuaObject
// trees are serialized (LuaObject::ByteSizeLong 0x6EA560 + InternalSerializeWithCachedSizesToArray 0x6F0630) and compared byte for byte
// (lua_encode_verify_* rows; the first mismatches are logged with both byte strings around the first difference).
// The order alternates per call (ours first on odd calls), and both are timed: the in-game per-call speed-up.
// Lua code that stock runs (metamethods, userdata conversion) runs twice in this mode.
#pragma once
#include <cstdint>
#include <cstring>
#include <cstdio>
#include <vector>

struct lua_State;

namespace lenc {

// ---- engine (stonehearthd.dll 1.1.0.949) ------------------------------------------------------------------------------
static const uint32_t kRvaEncode = 0x7C85E0;   // the hooked encoder (m, luabind::object*, Protocol::Value*)
static const uint8_t kPrologueEncode[16] = {0x4C,0x8B,0xDC,0x41,0x56,0x48,0x83,0xEC,0x70,0x49,0xC7,0x43,0xB8,0xFE,0xFF,0xFF};
static const size_t kStolenEncode = 5;         // mov r11,rsp; push r14
struct Fn { uint32_t rva; uint8_t prologue[16]; const char* name; };
enum { F_CONVERT, F_USERDATA, F_MUTUD, F_SETSTR, F_OBJNEW, F_TABLENEW, F_ENTRYNEW, F_RESERVE, F_OBJDEFAULT, F_MUTEXT,
       F_HCTOR, F_HDTOR, F_VALCTOR, F_VALDTOR, F_BYTESIZE, F_SERIALIZE, F_N };
static const Fn kFn[F_N] = {
    { 0x7BE680, {0x48,0x8B,0xC4,0x48,0x89,0x48,0x08,0x55,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56}, "convert (LuaToProtobuf)" },
    { 0x7C8980, {0x4C,0x89,0x44,0x24,0x18,0x48,0x89,0x54,0x24,0x10,0x48,0x89,0x4C,0x24,0x08,0x53}, "userdata -> Value" },
    { 0x6FDC40, {0x40,0x53,0x48,0x83,0xEC,0x20,0x83,0x49,0x10,0x02,0x48,0x8B,0xD9,0x48,0x83,0x79}, "LuaObject::mutable_userdata" },
    { 0x7CA290, {0x40,0x53,0x48,0x83,0xEC,0x50,0x48,0xC7,0x44,0x24,0x20,0xFE,0xFF,0xFF,0xFF,0x48}, "LuaObject string setter" },
    { 0x6E2080, {0x48,0x83,0xEC,0x38,0x48,0xC7,0x44,0x24,0x20,0xFE,0xFF,0xFF,0xFF,0x48,0x85,0xC9}, "new LuaObject(arena)" },
    { 0x6E20D0, {0x48,0x83,0xEC,0x38,0x48,0xC7,0x44,0x24,0x20,0xFE,0xFF,0xFF,0xFF,0x48,0x85,0xC9}, "new LuaObject_Table(arena)" },
    { 0x6E2120, {0x48,0x83,0xEC,0x38,0x48,0xC7,0x44,0x24,0x20,0xFE,0xFF,0xFF,0xFF,0x48,0x85,0xC9}, "new LuaObject_Table_Entry(arena)" },
    { 0x13C9220, {0x8B,0x41,0x08,0x3B,0xD0,0x7E,0x07,0x2B,0xD0,0xE9,0xBC,0x83,0xC9,0xFE,0xC3,0xCC}, "RepeatedPtrFieldBase::Reserve" },
    { 0x6FD290, {0x48,0x83,0xEC,0x28,0x8B,0x05,0xF6,0x74,0xCF,0x01,0x85,0xC0,0x74,0x0C,0x48,0x8D}, "LuaObject default instance" },
    { 0x13C03F0, {0x40,0x53,0x56,0x57,0x48,0x83,0xEC,0x40,0x41,0x0F,0xB6,0xF0,0xC7,0x44,0x24,0x28}, "ExtensionSet::MutableMessage" },
    { 0x1E3060, {0x48,0x89,0x5C,0x24,0x08,0x57,0x48,0x83,0xEC,0x20,0x48,0x8B,0xFA,0x48,0x89,0x11}, "luabind handle(L, index)" },
    { 0x1EC2F0, {0x40,0x53,0x48,0x83,0xEC,0x20,0x48,0x8B,0xD9,0x48,0x8B,0x09,0x48,0x85,0xC9,0x74}, "luabind object dtor" },
    { 0x6E82A0, {0x48,0x89,0x4C,0x24,0x08,0x53,0x48,0x83,0xEC,0x30,0x48,0xC7,0x44,0x24,0x20,0xFE}, "Protocol::Value ctor" },
    { 0x6E9B80, {0x40,0x57,0x48,0x83,0xEC,0x30,0x48,0xC7,0x44,0x24,0x20,0xFE,0xFF,0xFF,0xFF,0x48}, "Protocol::Value dtor" },
    { 0x6EA560, {0x40,0x53,0x55,0x56,0x57,0x48,0x83,0xEC,0x38,0x33,0xF6,0x48,0x8B,0xF9,0x89,0x74}, "LuaObject::ByteSizeLong (vtable 11)" },
    { 0x6F0630, {0x48,0x89,0x5C,0x24,0x10,0x48,0x89,0x6C,0x24,0x18,0x56,0x57,0x41,0x56,0x48,0x83}, "LuaObject::InternalSerializeWithCachedSizesToArray (vtable 15)" },
};
static const uint32_t kRvaExtNumber = 0x23F44A8;   // int: the LuaObject extension's field number (206, static data)
static const int kExtNumber = 206;
// the layout the inline stores rely on, as stock's own instructions (convert 0x7BE680, table 0x7C5E50)
struct Code { uint32_t rva; uint8_t len; uint8_t bytes[20]; const char* what; };
static const Code kCode[] = {
    { 0x7BF950, 11, {0x83,0x4E,0x10,0x20,0xC7,0x46,0x50,0x02,0x00,0x00,0x00}, "number: or [rsi+10h],20h; mov [rsi+50h],2" },
    { 0x7BF971, 9,  {0x83,0x4E,0x10,0x04,0xF2,0x0F,0x11,0x46,0x40}, "number: or [rsi+10h],4; movsd [rsi+40h],xmm0" },
    { 0x7BFC3F, 11, {0x83,0x4E,0x10,0x20,0xC7,0x46,0x50,0x01,0x00,0x00,0x00}, "boolean: type 1" },
    { 0x7BFC60, 7,  {0x83,0x4E,0x10,0x08,0x88,0x46,0x48}, "boolean: or [rsi+10h],8; mov [rsi+48h],al" },
    { 0x7BF64A, 11, {0x83,0x4E,0x10,0x20,0xC7,0x46,0x50,0x03,0x00,0x00,0x00}, "string: type 3" },
    { 0x7C0797, 18, {0x83,0x4E,0x10,0x20,0xC7,0x46,0x50,0x04,0x00,0x00,0x00,0x83,0x4E,0x10,0x10,0x89,0x46,0x4C}, "table: type 4, index +4Ch" },
    { 0x7C04B0, 11, {0x83,0x4E,0x10,0x20,0xC7,0x46,0x50,0x05,0x00,0x00,0x00}, "userdata: type 5" },
    { 0x7BFF30, 11, {0x83,0x4E,0x10,0x20,0xC7,0x46,0x50,0x07,0x00,0x00,0x00}, "function: type 7" },
    { 0x7C01F0, 11, {0x83,0x4E,0x10,0x20,0xC7,0x46,0x50,0x06,0x00,0x00,0x00}, "nil: type 6" },
    { 0x7C71D8, 9,  {0x83,0x4B,0x10,0x01,0x48,0x83,0x7B,0x18,0x00}, "entry key: or [rbx+10h],1; cmp [rbx+18h],0" },
    { 0x7C773C, 9,  {0x83,0x4B,0x10,0x02,0x48,0x83,0x7B,0x20,0x00}, "entry value: or [rbx+10h],2; cmp [rbx+20h],0" },
};
static const int kCodeN = (int)(sizeof kCode / sizeof kCode[0]);

// LuaObject (0x58): has-bits +0x10, tables RepeatedPtrField +0x18, string +0x30, userdata +0x38, number +0x40,
// bool +0x48, table index +0x4C, type +0x50. Entry (0x28): has-bits +0x10, key +0x18, value +0x20. Table (0x30):
// entries RepeatedPtrField +0x18. RepeatedPtrFieldBase: arena +0, current_size +8, total_size +0xC, rep +0x10
// (rep: int allocated_size, elements from +8). Internal metadata +8 (bit 0: an unknown-field container whose +8 is the
// arena).
enum { LO_HAS = 0x10, LO_TABLES = 0x18, LO_NUM = 0x40, LO_BOOL = 0x48, LO_INDEX = 0x4C, LO_TYPE = 0x50,
       EN_HAS = 0x10, EN_KEY = 0x18, EN_VALUE = 0x20, TB_ENTRIES = 0x18, VALUE_SIZE = 0x38 };
enum { T_BOOL = 1, T_NUMBER = 2, T_STRING = 3, T_TABLE = 4, T_USERDATA = 5, T_NIL = 6, T_FUNCTION = 7 };

struct LbObj { lua_State* L; int ref; int thref; };     // luabind::object: value ref, thread ref (-2 = none)
typedef void (*convert_t)(void* m, LbObj* v, void* o, void* root, LbObj* visited);
typedef void (*userdata_t)(void* m, LbObj* v, void* value);
typedef void* (*obj1_t)(void*);                        // mutable_userdata(o), new X(arena)
typedef void (*setstr_t)(void* o, const char* s);
typedef void (*reserve_t)(void* rpf, int n);
typedef void* (*objdefault_t)();
typedef void* (*mutext_t)(void* extset, int number, uint8_t type, void* prototype, void* descriptor);
typedef LbObj* (*hctor_t)(LbObj* h, lua_State* L, int idx);
typedef void (*hdtor_t)(LbObj* h);
typedef void* (*valctor_t)(void* v);
typedef void (*valdtor_t)(void* v, uint32_t flags);
typedef uint64_t (*encode_t)(uint64_t m, uint64_t obj, uint64_t out, uint64_t a4);
typedef uint64_t (*bytesize_t)(void* msg);
typedef uint8_t* (*serialize_t)(void* msg, bool deterministic, uint8_t* target);

static uint8_t* g_eng;
static convert_t f_convert; static userdata_t f_userdata; static obj1_t f_mutud, f_objnew, f_tablenew, f_entrynew;
static setstr_t f_setstr; static reserve_t f_reserve; static objdefault_t f_objdefault; static mutext_t f_mutext;
static hctor_t f_hctor; static hdtor_t f_hdtor; static valctor_t f_valctor; static valdtor_t f_valdtor;
static bytesize_t f_bytesize; static serialize_t f_serialize;   // LuaObject only (the verify compares LuaObject roots)
static encode_t g_orig;                                // stock's encoder (trampoline, or gap_probe's chain)
static int g_mode;                                     // 0 off, 1 on, 2 verify
static bool g_meta;                                    // lua_encode_meta: tables with a metatable / raw __type / __saved_variables here too

// ---- the Lua API (the game's lua-5.1.5.dll) ---------------------------------------------------------------------------
static const int kRegistry = -10000;
enum { LT_NIL, LT_BOOLEAN, LT_LIGHTUD, LT_NUMBER, LT_STRING, LT_TABLE, LT_FUNCTION, LT_USERDATA, LT_THREAD };
static int (*l_gettop)(lua_State*); static void (*l_settop)(lua_State*, int); static void (*l_pushvalue)(lua_State*, int);
static void (*l_rawgeti)(lua_State*, int, int); static int (*l_type)(lua_State*, int); static int (*l_next)(lua_State*, int);
static const char* (*l_tolstring)(lua_State*, int, size_t*); static double (*l_tonumber)(lua_State*, int);
static int (*l_toboolean)(lua_State*, int); static int (*l_getmetatable)(lua_State*, int); static void (*l_rawget)(lua_State*, int);
static void (*l_rawset)(lua_State*, int); static void (*l_pushlstring)(lua_State*, const char*, size_t);
static int (*l_checkstack)(lua_State*, int); static void (*l_createtable)(lua_State*, int, int);
static void (*l_pushinteger)(lua_State*, ptrdiff_t); static ptrdiff_t (*l_tointeger)(lua_State*, int);
static const void* (*l_topointer)(lua_State*, int); static void (*l_pushnil)(lua_State*);
static int (*l_ref)(lua_State*, int); static void (*l_unref)(lua_State*, int, int); static void (*l_replace)(lua_State*, int);

static bool load_api(HMODULE lua) {
#define LENC_GET(p, n) *(FARPROC*)&p = GetProcAddress(lua, n); if (!p) return false;
    LENC_GET(l_gettop, "lua_gettop") LENC_GET(l_settop, "lua_settop") LENC_GET(l_pushvalue, "lua_pushvalue")
    LENC_GET(l_rawgeti, "lua_rawgeti") LENC_GET(l_type, "lua_type") LENC_GET(l_next, "lua_next")
    LENC_GET(l_tolstring, "lua_tolstring") LENC_GET(l_tonumber, "lua_tonumber") LENC_GET(l_toboolean, "lua_toboolean")
    LENC_GET(l_getmetatable, "lua_getmetatable") LENC_GET(l_rawget, "lua_rawget") LENC_GET(l_rawset, "lua_rawset")
    LENC_GET(l_pushlstring, "lua_pushlstring") LENC_GET(l_checkstack, "lua_checkstack") LENC_GET(l_createtable, "lua_createtable")
    LENC_GET(l_pushinteger, "lua_pushinteger") LENC_GET(l_tointeger, "lua_tointeger") LENC_GET(l_topointer, "lua_topointer")
    LENC_GET(l_pushnil, "lua_pushnil") LENC_GET(l_ref, "luaL_ref") LENC_GET(l_unref, "luaL_unref") LENC_GET(l_replace, "lua_replace")
#undef LENC_GET
    return true;
}

// ---- counters --------------------------------------------------------------------------------------------------------
// (the last four only with lua_encode_meta: a lookup would call a function __index / index no table or too deep; "object"
// without __saved_variables (stock's error path); a __saved_variables chain longer than kMaxSv)
enum { D_METATABLE, D_RAWTYPE, D_RAWSV, D_FIELDS, D_LIGHTUD, D_THREAD, D_STACK, D_MT_FUNCTION, D_MT_OTHER, D_OBJECT_NOSV,
       D_SV_LONG, D_N };
static const char* const kDelName[D_N] = { "metatable", "raw_type", "raw_saved_variables", "fields_not_table", "light_userdata",
                                           "thread", "stack", "function_index", "other_index", "object_without_saved_variables",
                                           "saved_variables_chain" };
// lua_encode_meta: the tables resolved here (with a metatable / with raw keys), where __saved_variables led (a userdata:
// controller references; another table; a string, number, boolean or function; nowhere: the table itself), tables walked
enum { R_META, R_RAW, R_TO_USERDATA, R_TO_TABLE, R_TO_OTHER, R_SELF, R_HOPS, R_N };
static const char* const kResName[R_N] = { "metatable", "raw_keys", "to_userdata", "to_table", "to_other", "self", "index_hops" };
struct Stats {
    uint64_t calls = 0, fast = 0, encodes = 0, tables = 0, entries = 0, strings = 0, userdata = 0, visitedLua = 0;
    uint64_t skippedUnderscore = 0, skippedUdKey = 0, sharedRefs = 0;
    uint64_t del[D_N] = {};
    uint64_t res[R_N] = {};
    uint64_t verified = 0, mismatch = 0, verifyBytes = 0;
    int64_t qOrig = 0, qFast = 0;                      // verify: QPC ticks of stock's and ours (both orders)
    uint64_t nested = 0, exceptions = 0;
};
static Stats g_srv, g_oth;                             // server thread (plain), other threads (rare; racy counters)
static volatile DWORD* g_srvTid;

// ---- visited set: pointer map + one registry ref per table, until a Lua visited table is needed ------------------------
struct VisSlot { const void* p; int idx; int ref; uint32_t gen; };
struct VisMap {
    std::vector<VisSlot> slots; std::vector<int> order;   // order: slot indices in insertion order (for the Lua table)
    uint32_t gen = 1, mask = 0, used = 0;
    void reset() { if (++gen == 0) { gen = 1; for (auto& s : slots) s.gen = 0; } used = 0; order.clear(); }
    static uint32_t hash(const void* p) { uint64_t x = (uint64_t)p; x ^= x >> 29; x *= 0xBF58476D1CE4E5B9ull; return (uint32_t)(x >> 32); }
    void grow() {
        std::vector<VisSlot> old; old.swap(slots);
        const uint32_t n = old.empty() ? 64u : (uint32_t)old.size() * 2;
        slots.assign(n, VisSlot{ nullptr, 0, 0, 0 }); mask = n - 1;
        std::vector<int> oldOrder; oldOrder.swap(order);
        used = 0;
        for (int k : oldOrder) { const VisSlot& s = old[(size_t)k]; insert(s.p, s.idx, s.ref); }
    }
    int find(const void* p) const {
        if (slots.empty()) return -1;
        for (uint32_t h = hash(p) & mask;; h = (h + 1) & mask) {
            const VisSlot& s = slots[h];
            if (s.gen != gen) return -1;
            if (s.p == p) return s.idx;
        }
    }
    void insert(const void* p, int idx, int ref) {
        if ((used + 1) * 2 > slots.size()) grow();
        uint32_t h = hash(p) & mask;
        while (slots[h].gen == gen) h = (h + 1) & mask;
        slots[h] = VisSlot{ p, idx, ref, gen }; used++; order.push_back((int)h);
    }
};

struct Ctx {
    void* m; bool remote; lua_State* L; uint8_t* root; int base;   // base: stack top before the encode
    int sType, sSv, sFields, sIndex;                   // stack slots of "__type", "__saved_variables", "__fields", "__index"
    VisMap* map; int next = 0;                         // the next table number (stock: visited["n"])
    LbObj vh{ nullptr, -2, -2 };                       // the Lua visited table (luabind object), once a delegation needs it
    Stats* st; uint64_t tables = 0, entries = 0, strings = 0, userdata = 0, skipU = 0, skipUd = 0, shared = 0;
    uint64_t res[R_N] = {};
};

// one map per nesting level (an engine call made during an encode could encode again on the same thread)
static thread_local VisMap t_maps[4];
static thread_local int t_depth = 0;

// ---- protobuf: stock's inline code ----------------------------------------------------------------------------------
static inline void* arena_of(const uint8_t* msg) {
    const uint64_t meta = *(const uint64_t*)(msg + 8);
    return (meta & 1) ? *(void**)((meta & ~1ull) + 8) : (void*)(meta & ~1ull);
}
static inline uint8_t* rpf_add(uint8_t* f, obj1_t ctor) {   // RepeatedPtrFieldBase::Add<TypeHandler>()
    int* rep = *(int**)(f + 0x10);
    const int cur = *(int*)(f + 8);
    if (rep && cur < rep[0]) { *(int*)(f + 8) = cur + 1; return ((uint8_t**)(rep + 2))[cur]; }
    if (!rep || rep[0] == *(int*)(f + 0xC)) { f_reserve(f, *(int*)(f + 0xC) + 1); rep = *(int**)(f + 0x10); }
    rep[0]++;
    uint8_t* e = (uint8_t*)ctor(*(void**)f);
    ((uint8_t**)(rep + 2))[cur] = e;
    *(int*)(f + 8) = cur + 1;
    return e;
}
static inline uint8_t* entry_sub(uint8_t* e, int off, uint32_t bit) {   // mutable_key / mutable_value
    *(uint32_t*)(e + EN_HAS) |= bit;
    if (!*(uint8_t**)(e + off)) *(uint8_t**)(e + off) = (uint8_t*)f_objnew(arena_of(e));
    return *(uint8_t**)(e + off);
}
static inline void set_type(uint8_t* o, int t) { *(uint32_t*)(o + LO_HAS) |= 0x20; *(int32_t*)(o + LO_TYPE) = t; }

// ---- the walk ---------------------------------------------------------------------------------------------------------
static void conv_value(Ctx& c, int vi, uint8_t* o);

// RAII: a luabind object for the value at `idx` (luabind's own ctor and dtor, as stock's objects)
struct Handle {
    LbObj h{ nullptr, -2, -2 };
    Handle(lua_State* L, int idx) { f_hctor(&h, L, idx); }
    ~Handle() { f_hdtor(&h); }
    Handle(const Handle&) = delete; Handle& operator=(const Handle&) = delete;
};

// the Lua visited table, made from the map (every table numbered so far -> its number); from now on it is the set
static void make_lua_visited(Ctx& c) {
    if (c.vh.L) return;
    lua_State* L = c.L;
    l_createtable(L, 0, (int)c.map->order.size() + 1);
    for (int k : c.map->order) {
        const VisSlot& s = c.map->slots[(size_t)k];
        l_rawgeti(L, kRegistry, s.ref);
        l_pushinteger(L, s.idx);
        l_rawset(L, -3);
    }
    f_hctor(&c.vh, L, -1);
    l_settop(L, -2);
    c.st->visitedLua++;
}
static inline void lua_visited_n(Ctx& c, bool set) {   // visited["n"] = next (set) / next = visited["n"] (get)
    lua_State* L = c.L;
    l_rawgeti(L, kRegistry, c.vh.ref);
    l_pushlstring(L, "n", 1);
    if (set) { l_pushinteger(L, c.next); l_rawset(L, -3); }
    else { l_rawget(L, -2); c.next = (int)l_tointeger(L, -1); l_settop(L, -2); }
    l_settop(L, -2);
}
// stock's convert for this value, with the visited set as a Lua table
static void delegate(Ctx& c, int vi, uint8_t* o, int why) {
    c.st->del[why]++;
    make_lua_visited(c);
    lua_visited_n(c, true);
    {
        Handle v(c.L, vi);
        f_convert(c.m, &v.h, o, c.root, &c.vh);
    }
    lua_visited_n(c, false);
}
static int visited_find(Ctx& c, int ti) {
    if (!c.vh.L) return c.map->find(l_topointer(c.L, ti));
    lua_State* L = c.L;
    l_rawgeti(L, kRegistry, c.vh.ref);
    l_pushvalue(L, ti);
    l_rawget(L, -2);
    const int r = l_type(L, -1) == LT_NUMBER ? (int)l_tointeger(L, -1) : -1;
    l_settop(L, -3);
    return r;
}
static int visited_add(Ctx& c, int ti) {
    const int idx = c.next++;
    lua_State* L = c.L;
    if (!c.vh.L) {
        l_pushvalue(L, ti);
        const int ref = l_ref(L, kRegistry);           // the anchor (stock: the visited table's key)
        c.map->insert(l_topointer(L, ti), idx, ref);
    } else {
        l_rawgeti(L, kRegistry, c.vh.ref);
        l_pushvalue(L, ti);
        l_pushinteger(L, idx);
        l_rawset(L, -3);
        l_settop(L, -2);
    }
    return idx;
}

// a table whose lookups the caller made (stock's lua_table_to_protobuf) -> its number; `iter`: the table to iterate,
// ti itself or (remote mode) its truthy "__fields" table, on the stack
static int conv_table(Ctx& c, int ti, int iter) {
    const int found = visited_find(c, ti);
    if (found >= 0) { c.shared++; return found; }
    const int idx = visited_add(c, ti);
    c.tables++;
    uint8_t* tbl = rpf_add(c.root + LO_TABLES, f_tablenew);
    lua_State* L = c.L;
    const int top = l_gettop(L);                       // (ti need not be the top: a table key sits below its value)
    l_pushnil(L);
    while (l_next(L, iter)) {
        const int ki = l_gettop(L) - 1, vi = ki + 1;
        const int kt = l_type(L, ki);
        if (kt == LT_STRING && c.remote) {
            const char* s = l_tolstring(L, ki, nullptr);
            if (s[0] == '_' && strcmp(s, "__classname") != 0) { c.skipU++; l_settop(L, ki); continue; }
        }
        if (kt == LT_USERDATA) { c.skipUd++; l_settop(L, ki); continue; }
        uint8_t* e = rpf_add(tbl + TB_ENTRIES, f_entrynew);
        c.entries++;
        conv_value(c, ki, entry_sub(e, EN_KEY, 1));
        conv_value(c, vi, entry_sub(e, EN_VALUE, 2));
        l_settop(L, ki);
    }
    l_settop(L, top);
    return idx;
}

// stock's lua_gettable(t, key) on the table at ti (key: a stack slot), made without running Lua code (lvm.c
// luaV_gettable: a raw hit; else the metatable's __index: none -> nil, a function -> called, anything else -> indexed
// again, up to 100 times): pushes the value and returns -1; or pushes nothing and returns the delegation reason when
// the lookup would call a function, index something that is no table, or walk more than kMaxHops tables.
static const int kMaxHops = 32, kMaxSv = 64;
static int chain_get(Ctx& c, int ti, int key) {
    lua_State* L = c.L;
    const int base = l_gettop(L);
    l_pushvalue(L, ti);                                // base+1: the table looked into
    for (int hop = 1;; hop++) {
        l_pushvalue(L, key); l_rawget(L, base + 1);    // base+2: its raw value
        if (l_type(L, base + 2) != LT_NIL) { l_replace(L, base + 1); return -1; }
        l_settop(L, base + 1);
        if (!l_getmetatable(L, base + 1)) { l_settop(L, base); l_pushnil(L); return -1; }
        l_pushvalue(L, c.sIndex); l_rawget(L, base + 2);   // base+3: the metatable's raw __index (as fasttm)
        const int it = l_type(L, base + 3);
        if (it == LT_NIL) { l_settop(L, base); l_pushnil(L); return -1; }
        if (it != LT_TABLE) { l_settop(L, base); return it == LT_FUNCTION ? D_MT_FUNCTION : D_MT_OTHER; }
        if (hop >= kMaxHops) { l_settop(L, base); return D_MT_OTHER; }
        l_replace(L, base + 1);                        // that __index table is looked into next
        l_settop(L, base + 1);
        c.res[R_HOPS]++;
    }
}

// lua_encode_meta: a table stock's convert 0x7BE680 has to look into (a metatable, a raw "__type" / "__saved_variables"),
// with its lookups made by chain_get, in stock's order. Whenever a lookup cannot be made that way, or stock would take
// its error path, the whole value goes to stock's convert: nothing was numbered or written yet, and the lookups made
// so far run no code, so stock then does exactly what it does without us.
static void resolve(Ctx& c, int vi, uint8_t* o, bool meta) {
    lua_State* L = c.L;
    const int base = l_gettop(L);
    int why = chain_get(c, vi, c.sType);               // base+1: v["__type"]
    if (why >= 0) { delegate(c, vi, o, why); return; }
    const bool object = l_type(L, base + 1) == LT_STRING && strcmp(l_tolstring(L, base + 1, nullptr), "object") == 0;
    l_settop(L, base);
    if (object) {                                      // a class instance: it must delegate to its __saved_variables
        why = chain_get(c, vi, c.sSv);
        if (why >= 0) { delegate(c, vi, o, why); return; }
        const bool none = l_type(L, base + 1) == LT_NIL;
        l_settop(L, base);
        if (none) { delegate(c, vi, o, D_OBJECT_NOSV); return; }   // stock: type nil + an error log line
    }
    l_pushvalue(L, vi);                                // base+1: what stock converts (saved_variables_or_self 0x7BE4B0)
    bool moved = false;
    for (int n = 0;; n++) {
        if (n >= kMaxSv) { l_settop(L, base); delegate(c, vi, o, D_SV_LONG); return; }
        why = chain_get(c, base + 1, c.sSv);           // base+2
        if (why >= 0) { l_settop(L, base); delegate(c, vi, o, why); return; }
        if (l_toboolean(L, base + 2) != 1) { l_settop(L, base + 1); break; }
        l_replace(L, base + 1);
        moved = true;
        if (l_type(L, base + 1) != LT_TABLE) break;
    }
    const int ft = l_type(L, base + 1);
    if (ft == LT_TABLE) {
        int iter = base + 1;
        if (c.remote) {                                // stock: toboolean(v["__fields"]) == 1 -> iterate it
            why = chain_get(c, base + 1, c.sFields);   // base+2
            if (why >= 0) { l_settop(L, base); delegate(c, vi, o, why); return; }
            const bool truthy = l_toboolean(L, base + 2) == 1;
            if (truthy && l_type(L, base + 2) != LT_TABLE) { l_settop(L, base); delegate(c, vi, o, D_FIELDS); return; }
            if (truthy) iter = base + 2; else l_settop(L, base + 1);
        }
        const int idx = conv_table(c, base + 1, iter);
        set_type(o, T_TABLE);
        *(uint32_t*)(o + LO_HAS) |= 0x10; *(int32_t*)(o + LO_INDEX) = idx;
    } else if (ft == LT_LIGHTUD || ft == LT_THREAD) {  // stock throws for these: its own code does it
        l_settop(L, base); delegate(c, vi, o, ft == LT_LIGHTUD ? D_LIGHTUD : D_THREAD); return;
    } else {
        conv_value(c, base + 1, o);                    // userdata, string, number, boolean, function: stock's switch
    }
    l_settop(L, base);
    c.res[meta ? R_META : R_RAW]++;
    c.res[!moved ? R_SELF : ft == LT_USERDATA ? R_TO_USERDATA : ft == LT_TABLE ? R_TO_TABLE : R_TO_OTHER]++;
}

static void conv_value(Ctx& c, int vi, uint8_t* o) {
    lua_State* L = c.L;
    switch (l_type(L, vi)) {
    case LT_NIL: set_type(o, T_NIL); return;
    case LT_BOOLEAN:
        set_type(o, T_BOOL);
        *(uint32_t*)(o + LO_HAS) |= 8; *(uint8_t*)(o + LO_BOOL) = (uint8_t)(l_toboolean(L, vi) == 1);
        return;
    case LT_NUMBER:
        set_type(o, T_NUMBER);
        *(uint32_t*)(o + LO_HAS) |= 4; *(double*)(o + LO_NUM) = l_tonumber(L, vi);
        return;
    case LT_STRING:
        set_type(o, T_STRING);
        f_setstr(o, l_tolstring(L, vi, nullptr));
        c.strings++;
        return;
    case LT_FUNCTION: set_type(o, T_FUNCTION); return;
    case LT_USERDATA: {
        set_type(o, T_USERDATA);
        void* value = f_mutud(o);
        Handle v(L, vi);
        f_userdata(c.m, &v.h, value);
        c.userdata++;
        return;
    }
    case LT_TABLE: {
        if (!l_checkstack(L, 12)) { delegate(c, vi, o, D_STACK); return; }
        if (l_getmetatable(L, vi)) {
            l_settop(L, -2);
            if (!g_meta) { delegate(c, vi, o, D_METATABLE); return; }
            resolve(c, vi, o, true);
            return;
        }
        // stock's v["__type"] / v["__saved_variables"]: raw here (no metatable); anything there -> stock's steps
        l_pushvalue(L, c.sType); l_rawget(L, vi);
        const bool hasType = l_type(L, -1) != LT_NIL;
        l_pushvalue(L, c.sSv); l_rawget(L, vi);
        const bool hasSv = l_type(L, -1) != LT_NIL;
        l_settop(L, -3);
        if (g_meta && (hasType || hasSv)) { resolve(c, vi, o, false); return; }
        if (hasType) { delegate(c, vi, o, D_RAWTYPE); return; }
        if (hasSv) { delegate(c, vi, o, D_RAWSV); return; }
        int iter = vi;
        if (c.remote) {                                // stock: toboolean(v["__fields"]) == 1 -> iterate it
            l_pushvalue(L, c.sFields); l_rawget(L, vi);
            const int ft = l_type(L, -1);
            const bool truthy = l_toboolean(L, -1) == 1;
            if (truthy && ft != LT_TABLE) { l_settop(L, -2); delegate(c, vi, o, D_FIELDS); return; }
            if (truthy) iter = l_gettop(L); else l_settop(L, -2);
        }
        const int idx = conv_table(c, vi, iter);
        if (iter != vi) l_settop(L, -2);               // the "__fields" table
        set_type(o, T_TABLE);
        *(uint32_t*)(o + LO_HAS) |= 0x10; *(int32_t*)(o + LO_INDEX) = idx;
        return;
    }
    case LT_LIGHTUD: delegate(c, vi, o, D_LIGHTUD); return;   // stock throws "unknown type 2 in LuaToProtobuf"
    default: delegate(c, vi, o, D_THREAD); return;             // (thread) the same, type 8
    }
}

// restores the stack, drops the anchors and the visited object (also while an exception passes)
struct Scope {
    Ctx& c; lua_State* L; int top;
    Scope(Ctx& cx, lua_State* l, int t) : c(cx), L(l), top(t) { t_depth++; }
    ~Scope() {
        if (c.map) for (int k : c.map->order) l_unref(L, kRegistry, c.map->slots[(size_t)k].ref);
        if (c.vh.L) f_hdtor(&c.vh);
        l_settop(L, top);
        t_depth--;
    }
    Scope(const Scope&) = delete; Scope& operator=(const Scope&) = delete;
};

static inline Stats& stats() { return (g_srvTid && GetCurrentThreadId() == *g_srvTid) ? g_srv : g_oth; }

// ours: the same tree as stock's 0x7C85E0(m, obj, out)
static void encode_fast(void* m, LbObj* obj, uint8_t* out, Stats& st) {
    lua_State* L = obj->L;
    Ctx c;
    c.m = m; c.remote = (*(const int32_t*)((const uint8_t*)m + 8) & 2) != 0; c.L = L; c.st = &st;
    c.map = t_depth < 4 ? &t_maps[t_depth] : nullptr;
    VisMap local;
    if (!c.map) c.map = &local;
    c.map->reset();
    const int top = l_gettop(L);
    Scope scope(c, L, top);
    c.root = (uint8_t*)f_mutext(out + 8, *(const int32_t*)(g_eng + kRvaExtNumber), 11, f_objdefault(), nullptr);
    l_checkstack(L, 8);                                // (a failure shows up as D_STACK in conv_value)
    l_pushlstring(L, "__type", 6); c.sType = top + 1;
    l_pushlstring(L, "__saved_variables", 17); c.sSv = top + 2;
    l_pushlstring(L, "__fields", 8); c.sFields = top + 3;
    l_pushlstring(L, "__index", 7); c.sIndex = top + 4;
    l_rawgeti(L, kRegistry, obj->ref);
    conv_value(c, top + 5, c.root);
    st.encodes++; st.tables += c.tables; st.entries += c.entries; st.strings += c.strings; st.userdata += c.userdata;
    st.skippedUnderscore += c.skipU; st.skippedUdKey += c.skipUd; st.sharedRefs += c.shared;
    for (int i = 0; i < R_N; i++) st.res[i] += c.res[i];
    if (t_depth > 1) st.nested++;
}

// ---- verify ------------------------------------------------------------------------------------------------------------
static int g_mismatchLogged;
static bool serialize(void* msg, std::vector<uint8_t>& buf) {

    const uint64_t n = f_bytesize(msg);
    buf.resize((size_t)n + 16);
    uint8_t* end = f_serialize(msg, false, buf.data());
    const bool ok = end == buf.data() + n;
    buf.resize((size_t)n);
    return ok;
}
static void hexdump(char* out, size_t cap, const std::vector<uint8_t>& b, size_t from, size_t len) {
    size_t w = 0; out[0] = 0;
    for (size_t i = from; i < b.size() && i < from + len && w + 4 < cap; i++) w += (size_t)_snprintf_s(out + w, cap - w, _TRUNCATE, "%02X", b[i]);
}
static void compare(void* origRoot, void* fastRoot, Stats& st) {
    static thread_local std::vector<uint8_t> a, b;
    const bool okA = serialize(origRoot, a), okB = serialize(fastRoot, b);
    st.verified++; st.verifyBytes += a.size();
    if (okA && okB && a == b) return;
    st.mismatch++;
    if (g_mismatchLogged >= 8) return;
    g_mismatchLogged++;
    size_t d = 0;
    while (d < a.size() && d < b.size() && a[d] == b[d]) d++;
    const size_t from = d > 24 ? d - 24 : 0;
    char ha[160], hb[160];
    hexdump(ha, sizeof ha, a, from, 64); hexdump(hb, sizeof hb, b, from, 64);
    logf("lua_encode_fast VERIFY MISMATCH %d: stock %zu bytes%s, ours %zu bytes%s, first difference at %zu; from byte %zu: stock %s / ours %s",
         g_mismatchLogged, a.size(), okA ? "" : " (size check failed)", b.size(), okB ? "" : " (size check failed)", d, from, ha, hb);
}

static inline int64_t qpc_now() { LARGE_INTEGER q; QueryPerformanceCounter(&q); return q.QuadPart; }

// the hook (0x7C85E0): rcx = marshaller, rdx = luabind::object*, r8 = Protocol::Value*
static uint64_t hk_encode(uint64_t m, uint64_t obj, uint64_t out, uint64_t a4) {
    Stats& st = stats();
    st.calls++;
    LbObj* o = (LbObj*)obj;
    if (!g_mode || !o || !o->L || !out) return g_orig(m, obj, out, a4);
    if (g_mode == 1) {
        encode_fast((void*)m, o, (uint8_t*)out, st);
        st.fast++;
        return 0;
    }
    // verify: stock fills `out` (used), ours a scratch Value; alternate the order, time both
    alignas(16) uint8_t scratch[VALUE_SIZE + 8];
    f_valctor(scratch);
    struct ScratchGuard { uint8_t* p; ~ScratchGuard() { f_valdtor(p, 0); } } guard{ scratch };
    const bool oursFirst = (st.verified & 1) != 0;
    int64_t t0 = qpc_now(), t1, t2;
    uint64_t r;
    if (oursFirst) {
        encode_fast((void*)m, o, scratch, st);
        t1 = qpc_now();
        r = g_orig(m, obj, out, a4);
        t2 = qpc_now();
        st.qFast += t1 - t0; st.qOrig += t2 - t1;
    } else {
        r = g_orig(m, obj, out, a4);
        t1 = qpc_now();
        encode_fast((void*)m, o, scratch, st);
        t2 = qpc_now();
        st.qOrig += t1 - t0; st.qFast += t2 - t1;
    }
    void* rootOrig = f_mutext((uint8_t*)out + 8, *(const int32_t*)(g_eng + kRvaExtNumber), 11, f_objdefault(), nullptr);
    void* rootFast = f_mutext(scratch + 8, *(const int32_t*)(g_eng + kRvaExtNumber), 11, f_objdefault(), nullptr);
    compare(rootOrig, rootFast, st);
    return r;
}

// ---- install ----------------------------------------------------------------------------------------------------------
// The engine checks: every callee's first 16 bytes, the field stores stock's code makes (kCode), the extension number.
static bool engine_ok(const uint8_t* e, char* why, size_t whyLen) {
    for (int i = 0; i < F_N; i++)
        if (memcmp(e + kFn[i].rva, kFn[i].prologue, 16) != 0) { _snprintf_s(why, whyLen, _TRUNCATE, "%s 0x%X: engine bytes differ", kFn[i].name, kFn[i].rva); return false; }
    for (int i = 0; i < kCodeN; i++)
        if (memcmp(e + kCode[i].rva, kCode[i].bytes, kCode[i].len) != 0) { _snprintf_s(why, whyLen, _TRUNCATE, "0x%X (%s): engine bytes differ", kCode[i].rva, kCode[i].what); return false; }
    if (*(const int32_t*)(e + kRvaExtNumber) != kExtNumber) { _snprintf_s(why, whyLen, _TRUNCATE, "the LuaObject extension number is not %d", kExtNumber); return false; }
    return true;
}
static void bind(uint8_t* e) {
    g_eng = e;
    f_convert = (convert_t)(e + kFn[F_CONVERT].rva); f_userdata = (userdata_t)(e + kFn[F_USERDATA].rva);
    f_mutud = (obj1_t)(e + kFn[F_MUTUD].rva); f_setstr = (setstr_t)(e + kFn[F_SETSTR].rva);
    f_objnew = (obj1_t)(e + kFn[F_OBJNEW].rva); f_tablenew = (obj1_t)(e + kFn[F_TABLENEW].rva);
    f_entrynew = (obj1_t)(e + kFn[F_ENTRYNEW].rva); f_reserve = (reserve_t)(e + kFn[F_RESERVE].rva);
    f_objdefault = (objdefault_t)(e + kFn[F_OBJDEFAULT].rva); f_mutext = (mutext_t)(e + kFn[F_MUTEXT].rva);
    f_hctor = (hctor_t)(e + kFn[F_HCTOR].rva); f_hdtor = (hdtor_t)(e + kFn[F_HDTOR].rva);
    f_valctor = (valctor_t)(e + kFn[F_VALCTOR].rva); f_valdtor = (valdtor_t)(e + kFn[F_VALDTOR].rva);
    f_bytesize = (bytesize_t)(e + kFn[F_BYTESIZE].rva); f_serialize = (serialize_t)(e + kFn[F_SERIALIZE].rva);
}
// `chain`: when another detour already owns the site (gap_probe), the address of its "original" slot: ours goes behind
// it (that detour calls ours, ours calls the slot's old value). Returns true when on.
static bool install(HMODULE eng, HMODULE lua, int mode, volatile DWORD* serverTid, void** chain = nullptr, bool meta = false) {
    if (mode <= 0) return false;
    g_srvTid = serverTid;
    uint8_t* e = (uint8_t*)eng;
    if (!lua || !load_api(lua)) { logf("lua_encode_fast: NOT applied (a lua-5.1.5.dll export is missing)"); return false; }
    char why[160] = "";
    if (!engine_ok(e, why, sizeof why)) { logf("lua_encode_fast: NOT applied (%s)", why); return false; }
    bind(e);
    g_mode = mode;
    g_meta = meta;
    if (chain && *chain) {
        g_orig = (encode_t)*chain;
        MemoryBarrier();
        *chain = (void*)hk_encode;
    } else {
        g_orig = nullptr;
        if (!install_hook(e + kRvaEncode, kPrologueEncode, kStolenEncode, (void*)hk_encode, "Lua data encode (lua_encode_fast)", (void**)&g_orig)
            || !g_orig) { g_mode = 0; logf("lua_encode_fast: NOT applied (0x%X: hook failed)", kRvaEncode); return false; }
    }
    logf("lua_encode_fast (the DataStore Lua-data encoder 0x7C85E0 walked with the Lua API, same tree; exact): ON%s%s%s",
         chain && g_orig ? " (behind gap_probe's detour)" : "",
         meta ? "; lua_encode_meta: tables with a metatable too, when their lookups need no function __index" : "",
         mode >= 2 ? " - VERIFY: stock's tree is used, ours is built too and the bytes are compared" : "");
    return true;
}

// ---- dobj_encode_direct (send path piece 1b): the streaming save straight into the message ------------------------------
// lua::DataObject::SaveValue 0xE24630(this, store, mode, out) in mode 2 (streaming) with dirty set (+0x98), stock:
//   the script host check 0xC60CC0(*(store+0x30)) (0 -> its error path); marshaller {store, 2} (0x7BDC50);
//   Value::Clear(this+0x60) 0x6EC2E0; encode(&m, this, this+0x60) 0x7C85E0; dirty = 0;
//   out->mutable_object() 0x6FDB10; that Value's CopyFrom(this+0x60) 0x6EDEA0.
// With dobj_cache_drop=2 the hook (hk_dobj_save) then destroys that cache and sets dirty again: the cache is only a
// detour. dobj_encode_direct=1, when that drop is going to happen anyway: the same host check and marshaller, then
// out->mutable_object(), Value::Clear on it (what CopyFrom starts with) and the encode straight into it. No cache
// allocations, no CopyFrom, no frees in the drop, and the encode reuses the cleared tree of the streamer's reused
// message. Same bytes: CopyFrom = Clear + MergeFrom, and MergeFrom copies the set fields and the repeated elements in
// order; an encode into a cleared tree sets the same fields as one into an empty tree (proto2 Clear resets every
// has-bit; the kept elements and sub-messages are written over, never read). The offline test runs both, object after
// object, into one reused Value (section S).
// Only when: mode 2, dirty, the drop applies, out has no object yet (+0x10 bit 2), remote_probe off (it reads the
// cache). A failing host check runs stock's code (its error path; the check then runs twice). If the encode throws,
// out's object is cleared and its has-bit taken back, so out is as stock leaves it (stock throws before touching out).
// dobj_encode_direct=2 (verify): stock's path fills out (used); the direct encode runs into a scratch Value reused the
// same way (cleared each time), and the LuaObject bytes are compared. The Lua data is then encoded twice per save.
static const uint32_t kRvaValueClear = 0x6EC2E0, kRvaValueCopyFrom = 0x6EDEA0, kRvaMutableObject = 0x6FDB10, kRvaHostCheck = 0xC60CC0;
// stock's code this replaces, byte for byte (the rel32 calls pin their thunks): the host check and the mode-2 path
static const uint32_t kRvaSaveHostCheck = 0xE2466A, kRvaSaveMode2 = 0xE2491E;
static const uint8_t kSaveHostCheck[18] = {0x48,0x8B,0x4A,0x30,0xE8,0x9F,0x56,0x1F,0xFF,0x48,0x85,0xC0,0x0F,0x85,0xA2,0x02,0x00,0x00};
static const uint8_t kSaveMode2[129] = {
    0x41,0x83,0xFE,0x02,0x74,0x2A,0x45,0x33,0xC0,0x48,0x8B,0xD3,0x48,0x8D,0x4C,0x24,0x20,0xE8,0x30,0x96,0x21,0xFF,0x48,0x8B,0xCE,0xE8,0x83,0x31,0x26,0xFF,0x4C,0x8B,
    0xC0,0x48,0x8B,0xD7,0x48,0x8D,0x4C,0x24,0x20,0xE8,0xA6,0xB0,0x1E,0xFF,0xEB,0x51,0x44,0x38,0xBF,0x98,0x00,0x00,0x00,0x74,0x34,0x41,0xB8,0x02,0x00,0x00,0x00,0x48,
    0x8B,0xD3,0x48,0x8D,0x4C,0x24,0x20,0xE8,0xFA,0x95,0x21,0xFF,0x48,0x8D,0x4F,0x60,0xE8,0x1E,0x1D,0x22,0xFF,0x4C,0x8D,0x47,0x60,0x48,0x8B,0xD7,0x48,0x8D,0x4C,0x24,
    0x20,0xE8,0x6E,0xB0,0x1E,0xFF,0x44,0x88,0xBF,0x98,0x00,0x00,0x00,0x48,0x8B,0xCE,0xE8,0x2C,0x31,0x26,0xFF,0x48,0x8B,0xC8,0x48,0x8D,0x57,0x60,0xE8,0x1B,0x4D,0x23,
    0xFF };
static const Code kDirectFns[] = {
    { 0x6EC2E0, 16, {0x40,0x53,0x48,0x83,0xEC,0x20,0x48,0x8B,0xD9,0x48,0x83,0xC1,0x08,0xE8,0x1A,0xFE}, "Protocol::Value::Clear" },
    { 0x6EDEA0, 16, {0x48,0x3B,0xD1,0x74,0x52,0x48,0x89,0x5C,0x24,0x08,0x57,0x48,0x83,0xEC,0x20,0x48}, "Protocol::Value::CopyFrom" },
    { 0x6FDB10, 20, {0x40,0x53,0x48,0x83,0xEC,0x20,0x83,0x49,0x10,0x02,0x48,0x8B,0xD9,0x48,0x83,0x79,0x20,0x00,0x75,0x38}, "LuaDataObject::mutable_object (has-bit +10h bit 2, +20h)" },
    { 0xC60CC0, 16, {0x40,0x55,0x48,0x8B,0xEC,0x48,0x83,0xEC,0x70,0x48,0xC7,0x45,0xC0,0xFE,0xFF,0xFF}, "script host check" },
    { 0x7BDC50, 11, {0x48,0x89,0x11,0x48,0x8B,0xC1,0x44,0x89,0x41,0x08,0xC3}, "marshaller ctor {store, flags}" },
};
struct DirStats {
    uint64_t saves = 0, direct = 0, hasObject = 0, hostFail = 0, exceptions = 0, verified = 0, mismatch = 0, verifyBytes = 0;
    int64_t qStock = 0, qDirect = 0;                   // verify: QPC ticks of stock's whole path (+ the drop) and the direct one
};
static DirStats g_dd;                                  // the streamer (server thread)
static int g_ddMode;                                   // 0 off, 1 on, 2 verify
typedef uint64_t (*hostcheck_t)(void* L);
typedef void (*vclear_t)(void* v);
static hostcheck_t f_hostcheck; static obj1_t f_mutobj; static vclear_t f_vclear;
struct Marsh2 { void* store; int32_t flags; int32_t pad; };   // stock's marshaller (16 bytes on its stack)

static bool direct_install(HMODULE eng, int mode) {
    if (mode <= 0) return false;
    uint8_t* e = (uint8_t*)eng;
    const char* bad = nullptr;
    if (memcmp(e + kRvaSaveHostCheck, kSaveHostCheck, sizeof kSaveHostCheck) != 0) bad = "SaveValue's host check";
    else if (memcmp(e + kRvaSaveMode2, kSaveMode2, sizeof kSaveMode2) != 0) bad = "SaveValue's mode-2 path";
    else if (memcmp(e + kFn[F_VALCTOR].rva, kFn[F_VALCTOR].prologue, 16) != 0 || memcmp(e + kFn[F_VALDTOR].rva, kFn[F_VALDTOR].prologue, 16) != 0
             || memcmp(e + kFn[F_OBJDEFAULT].rva, kFn[F_OBJDEFAULT].prologue, 16) != 0 || memcmp(e + kFn[F_MUTEXT].rva, kFn[F_MUTEXT].prologue, 16) != 0
             || memcmp(e + kFn[F_BYTESIZE].rva, kFn[F_BYTESIZE].prologue, 16) != 0 || memcmp(e + kFn[F_SERIALIZE].rva, kFn[F_SERIALIZE].prologue, 16) != 0)
        bad = "a protobuf function";
    else if (*(const int32_t*)(e + kRvaExtNumber) != kExtNumber) bad = "the LuaObject extension number";
    for (const Code& c : kDirectFns) if (!bad && memcmp(e + c.rva, c.bytes, c.len) != 0) bad = c.what;
    if (bad) { logf("dobj_encode_direct: NOT applied (%s: engine bytes differ)", bad); return false; }
    bind(e);
    f_hostcheck = (hostcheck_t)(e + kRvaHostCheck); f_mutobj = (obj1_t)(e + kRvaMutableObject); f_vclear = (vclear_t)(e + kRvaValueClear);
    g_ddMode = mode;
    logf("dobj_encode_direct (the streaming DataStore save encodes straight into the message: no cache, no CopyFrom; exact): ON%s",
         mode >= 2 ? " - VERIFY: stock's path is used, the direct encode runs into a scratch Value and the bytes are compared" : "");
    return true;
}
// mode 1: true = done (out's object holds the encode; the cache is untouched, dirty still set); false = run stock's
static bool direct_save(uint8_t* self, uint8_t* store, uint8_t* out) {
    g_dd.saves++;
    if (*(const uint32_t*)(out + 0x10) & 2) { g_dd.hasObject++; return false; }
    if (!f_hostcheck(*(void**)(store + 0x30))) { g_dd.hostFail++; return false; }
    Marsh2 m{ store, 2, 0 };
    uint8_t* v = (uint8_t*)f_mutobj(out);
    f_vclear(v);
    try {
        ((encode_t)(g_eng + kRvaEncode))((uint64_t)&m, (uint64_t)self, (uint64_t)v, 0);   // through the hooks on 0x7C85E0
    } catch (...) {
        f_vclear(v);
        *(uint32_t*)(out + 0x10) &= ~2u;
        g_dd.exceptions++;
        throw;
    }
    g_dd.direct++;
    return true;
}
// mode 2: hk_dobj_save times stock's path (SaveValue + the drop) and adds it here
static void direct_add_stock_ticks(int64_t t) { g_dd.qStock += t; }
// mode 2, after stock's path filled out: the direct encode into a reused scratch Value, the bytes compared
static int g_ddMismatchLogged;
static void direct_check(uint8_t* self, uint8_t* store, uint8_t* out) {
    g_dd.saves++;
    static thread_local struct Scratch { alignas(16) uint8_t v[VALUE_SIZE + 8]; bool made = false; } s;
    if (!s.made) { f_valctor(s.v); s.made = true; }   // (kept for the run: reused like the streamer's message)
    Marsh2 m{ store, 2, 0 };
    const int64_t t0 = qpc_now();
    f_vclear(s.v);
    ((encode_t)(g_eng + kRvaEncode))((uint64_t)&m, (uint64_t)self, (uint64_t)s.v, 0);
    g_dd.qDirect += qpc_now() - t0;
    static thread_local std::vector<uint8_t> a, b;
    const int ext = *(const int32_t*)(g_eng + kRvaExtNumber);
    const bool okA = serialize(f_mutext((uint8_t*)f_mutobj(out) + 8, ext, 11, f_objdefault(), nullptr), a);
    const bool okB = serialize(f_mutext(s.v + 8, ext, 11, f_objdefault(), nullptr), b);
    g_dd.verified++; g_dd.verifyBytes += a.size();
    if (okA && okB && a == b) return;
    g_dd.mismatch++;
    if (g_ddMismatchLogged >= 8) return;
    g_ddMismatchLogged++;
    size_t d = 0;
    while (d < a.size() && d < b.size() && a[d] == b[d]) d++;
    const size_t from = d > 24 ? d - 24 : 0;
    char ha[160], hb[160];
    hexdump(ha, sizeof ha, a, from, 64); hexdump(hb, sizeof hb, b, from, 64);
    logf("dobj_encode_direct VERIFY MISMATCH %d: stock %zu bytes%s, direct %zu bytes%s, first difference at %zu; from byte %zu: stock %s / direct %s",
         g_ddMismatchLogged, a.size(), okA ? "" : " (size check failed)", b.size(), okB ? "" : " (size check failed)", d, from, ha, hb);
}

// ---- output -----------------------------------------------------------------------------------------------------------
static uint64_t del_total(const Stats& s) { uint64_t t = 0; for (int i = 0; i < D_N; i++) t += s.del[i]; return t; }
static void direct_summary(FILE* f, uint64_t gameTicks) {
    if (!g_ddMode) return;
    const DirStats d = g_dd;
    LARGE_INTEGER qf; QueryPerformanceFrequency(&qf);
    const double us = 1e6 / (double)qf.QuadPart, nv = d.verified ? (double)d.verified : 1.0, div = gameTicks ? (double)gameTicks : 1.0;
    fprintf(f, "dobj_encode_direct\t%d\ndobj_direct_saves\t%llu\ndobj_direct_saves_per_tick\t%.2f\ndobj_direct_done\t%llu\n"
               "dobj_direct_fallback_has_object\t%llu\ndobj_direct_fallback_host_check\t%llu\ndobj_direct_exceptions\t%llu\n"
               "dobj_direct_verified\t%llu\ndobj_direct_verify_mismatches\t%llu\ndobj_direct_verify_bytes\t%llu\n"
               "dobj_direct_verify_stock_us_per_save\t%.2f\ndobj_direct_verify_direct_us_per_save\t%.2f\n",
            g_ddMode, (unsigned long long)d.saves, d.saves / div, (unsigned long long)d.direct, (unsigned long long)d.hasObject,
            (unsigned long long)d.hostFail, (unsigned long long)d.exceptions, (unsigned long long)d.verified, (unsigned long long)d.mismatch,
            (unsigned long long)d.verifyBytes, d.qStock * us / nv, d.qDirect * us / nv);
}
static void summary(FILE* f, uint64_t gameTicks) {
    direct_summary(f, gameTicks);
    if (!g_mode) return;
    const Stats s = g_srv, o = g_oth;
    const double div = gameTicks ? (double)gameTicks : 1.0;
    LARGE_INTEGER qf; QueryPerformanceFrequency(&qf);
    const double us = 1e6 / (double)qf.QuadPart, nv = s.verified ? (double)s.verified : 1.0;
    fprintf(f, "lua_encode_fast\t%d\nlua_encode_calls\t%llu\nlua_encode_calls_per_tick\t%.2f\nlua_encode_encodes\t%llu\n"
               "lua_encode_tables\t%llu\nlua_encode_entries\t%llu\nlua_encode_strings\t%llu\nlua_encode_userdata\t%llu\n"
               "lua_encode_shared_tables\t%llu\nlua_encode_skipped_underscore_keys\t%llu\nlua_encode_skipped_userdata_keys\t%llu\n"
               "lua_encode_delegated\t%llu\nlua_encode_lua_visited_tables\t%llu\nlua_encode_nested\t%llu\n"
               "lua_encode_verified\t%llu\nlua_encode_verify_mismatches\t%llu\nlua_encode_verify_bytes\t%llu\n"
               "lua_encode_verify_stock_us_per_call\t%.2f\nlua_encode_verify_ours_us_per_call\t%.2f\n"
               "lua_encode_other_threads_calls\t%llu\nlua_encode_other_threads_verified\t%llu\nlua_encode_other_threads_mismatches\t%llu\n",
            g_mode, (unsigned long long)s.calls, s.calls / div, (unsigned long long)s.encodes, (unsigned long long)s.tables,
            (unsigned long long)s.entries, (unsigned long long)s.strings, (unsigned long long)s.userdata, (unsigned long long)s.sharedRefs,
            (unsigned long long)s.skippedUnderscore, (unsigned long long)s.skippedUdKey, (unsigned long long)del_total(s),
            (unsigned long long)s.visitedLua, (unsigned long long)s.nested, (unsigned long long)s.verified,
            (unsigned long long)s.mismatch, (unsigned long long)s.verifyBytes, s.qOrig * us / nv, s.qFast * us / nv,
            (unsigned long long)o.calls, (unsigned long long)o.verified, (unsigned long long)o.mismatch);
    for (int i = 0; i < D_N; i++) fprintf(f, "lua_encode_delegated_%s\t%llu\n", kDelName[i], (unsigned long long)s.del[i]);
    fprintf(f, "lua_encode_meta\t%d\n", g_meta ? 1 : 0);
    for (int i = 0; i < R_N; i++) fprintf(f, "lua_encode_resolved_%s\t%llu\n", kResName[i], (unsigned long long)s.res[i]);
}
static void log_minute(uint64_t gameTicks) {
    if (g_ddMode) {
        const DirStats d = g_dd;
        LARGE_INTEGER qf; QueryPerformanceFrequency(&qf);
        const double us = 1e6 / (double)qf.QuadPart, nv = d.verified ? (double)d.verified : 1.0;
        logf("dobj_encode_direct%s: %llu streaming saves, %llu direct, fallbacks: %llu out already had an object, %llu host check; "
             "%llu exceptions; %llu verified, %llu MISMATCHES, stock path %.2f us / direct %.2f us per save",
             g_ddMode >= 2 ? " VERIFY" : "", (unsigned long long)d.saves, (unsigned long long)d.direct, (unsigned long long)d.hasObject,
             (unsigned long long)d.hostFail, (unsigned long long)d.exceptions, (unsigned long long)d.verified, (unsigned long long)d.mismatch,
             d.qStock * us / nv, d.qDirect * us / nv);
    }
    if (!g_mode) return;
    const Stats s = g_srv;
    const double div = gameTicks ? (double)gameTicks : 1.0;
    LARGE_INTEGER qf; QueryPerformanceFrequency(&qf);
    const double us = 1e6 / (double)qf.QuadPart, nv = s.verified ? (double)s.verified : 1.0;
    char why[400] = ""; size_t w = 0;
    for (int i = 0; i < D_N; i++)
        if (s.del[i] && w < sizeof(why) - 64)
            w += (size_t)_snprintf_s(why + w, sizeof(why) - w, _TRUNCATE, "%s%s %llu", w ? ", " : "", kDelName[i], (unsigned long long)s.del[i]);
    char res[300] = "";
    if (g_meta)
        _snprintf_s(res, sizeof res, _TRUNCATE, ", resolved here: %llu with a metatable + %llu with raw keys (-> userdata %llu, "
                    "-> table %llu, -> other %llu, itself %llu; %llu __index hops)", (unsigned long long)s.res[R_META],
                    (unsigned long long)s.res[R_RAW], (unsigned long long)s.res[R_TO_USERDATA], (unsigned long long)s.res[R_TO_TABLE],
                    (unsigned long long)s.res[R_TO_OTHER], (unsigned long long)s.res[R_SELF], (unsigned long long)s.res[R_HOPS]);
    logf("lua_encode_fast%s (server thread): %llu encodes (%.1f per tick), %llu tables, %llu entries, %llu userdata, %llu delegated "
         "to stock's convert%s%s%s%s; %llu verified, %llu MISMATCHES, stock %.2f us / ours %.2f us per call; other threads %llu calls, "
         "%llu mismatches",
         g_mode >= 2 ? " VERIFY" : "", (unsigned long long)s.encodes, s.encodes / div, (unsigned long long)s.tables,
         (unsigned long long)s.entries, (unsigned long long)s.userdata, (unsigned long long)del_total(s), w ? " (" : "", why,
         w ? ")" : "", res, (unsigned long long)s.verified, (unsigned long long)s.mismatch, s.qOrig * us / nv, s.qFast * us / nv,
         (unsigned long long)g_oth.calls, (unsigned long long)g_oth.mismatch);
}

}  // namespace lenc
