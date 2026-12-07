// eq_fast.h - exact fast path for luabind `==` / `~=` on the engine's Entity and Point3 (features.ini eq_fast; 1.1 items
// 23/26, docs\lb_census_item23.md section 8). Included by stonehearth_expanded.cpp after install_hook() / logf().
//
// Stock (engine build TDS 0x5C33BC76, luabind master after 0.9.1): every luabind C++ instance shares one metatable whose
// __eq is a closure of dispatch_operator 0x10DA030 (upvalues "__eq", false). For `a == b` on two userdata the VM calls it
// with (a, b). It checks that a is a luabind instance (metatable[1] is get_instance_value), pushes "__eq" and does
// lua_gettable(a): a's metatable's raw __index is get_instance_value 0x10DA2C0, a C call (luaD_call, which ends with a GC
// check, the stack then [a, b, "__eq", f]) doing a rawget in the instance's environment (the class table). Then
// lua_insert + lua_call(f, a, b) (a second luaD_call; its GC check sees [result]). For Entity / Point3, f is the luabind
// function the engine registered: a C closure of function_object_impl<..>::entry_point (via its ILT thunk) whose upvalue 1
// holds the function_object. entry_point scores the overload chain; invoke checks arity 2, then per argument
// get_instance, holder non-null [and not const for Entity&], and the holder's own get(cast graph,
// registered_class<T>::id) giving a pointer and a score. The single winner calls the operator execute(L, T&, T&) through
// the function_object's f (+0x48), which pushes the boolean:
//   - Entity (0x166E8C0) compares the two Entity* (identity);
//   - Point3 (Point<double,3>, 0x9B4BC0) compares x, y, z with ucomisd (-0.0 == 0.0, NaN never equal).
// Who builds these objects (the engine is an incremental-link build: a function whose address is taken is mostly
// referenced through its ILT `jmp` thunk): the "__eq" memfun_registration (luabind_op_eq_1660970 / _964350) stores
// name "__eq" (0x1C1A140) and f = the operator's ILT thunk (0x743F2 / 0x4F47B, NOT the body); its register_ builds the
// function_object_impl (0x16681C0 / 0x98C820: vtable, entry = the entry_point's ILT thunk 0x884CE / 0x2A08B, f at +0x48)
// and make_function (0x10E0A70) pushes the closure (f = entry, upvalues: the function_object* userdata, &function_tag).
// 2026-12-03 fix: the first build compared +0x48 with the operator's body, so in game every == fell back
// (not_engine_eq, verify run 20261203_171145: 9.4 M on the server thread, 0 fast); the offline test had built its function
// objects from the same wrong assumption. Now install reads the registration code itself (below) and the test builds its
// function objects from those instructions in the real image.
//
// eq_fast=1: an entry hook on dispatch_operator reads the same Lua tables itself (no Lua API calls, no __index C call, no
// second call frame, no overload scoring). It answers only when all of this holds at THIS call; otherwise the engine's own
// code runs, untouched (nothing has been written by then):
//   - the running closure's upvalue 1 is "__eq", upvalue 2 false (nil), exactly 2 arguments (what the VM passes);
//   - no call / return hook (stock makes 2 more C calls a hook would see);
//   - stock's 2 nested calls would not change the Lua stack or the C-call depth state:
//       the C-call depth leaves room (at depth 199 of 200 stock raises "C stack overflow");
//       the stack has more than 24 free slots (else stock's luaD_checkstack grows it: an allocation);
//       a free CallInfo is left (else stock's inc_ci grows the array);
//   - both operands are luabind instances: full userdata whose metatable[1] is the get_instance_value C function (the
//     test of get_instance 0x10DA210; a light userdata goes to stock);
//   - gettable(a, "__eq") gives the engine's operator:
//       a's metatable has a raw __index that is the get_instance_value C function (luaT_gettmbyobj reads it raw);
//       a's environment holds a raw "__eq": a C closure whose function is the Entity / Point3 entry thunk;
//       its upvalue 1 (a full userdata) holds a function_object of exactly that function_object_impl type (vtable),
//       with the same entry, f = the engine's operator exactly as its registration stored it (the ILT thunk; any
//       other function of the same signature falls through), and no further overload (next = null);
//     a Lua override (Entity.__eq = f, a changed __index, an environment without "__eq") falls through;
//   - both holders exist (and for Entity& neither is const).
// The table reads are Lua 5.1's own lookups (luaH_getnum(mt, 1), luaH_getstr(mt, "__index"), luaH_getstr(env, "__eq"):
// main position, then the collision chain). The object layouts they use are checked once, on the first call, against the
// Lua API on a private lua_State (probe(): offsets, the header byte that our build adds, the string and number hashes on
// tables of many sizes, the GC counters); a difference turns the fast path off for good (the engine's code answers).
// Then it does what stock does from that point on:
//   1. stock's first GC check (end of the __index call): if a step is due (totalbytes >= GCthreshold, the condition of
//      luaC_checkGC), the stack is made [a, b, "__eq", f] as in stock, the step runs (lua_pushlstring of the interned
//      "__eq": its luaC_checkGC; no allocation), and stock's own continuation follows: lua_insert + lua_call of f (a
//      finalizer may have run, so nothing read before is reused);
//   2. each holder's own get(), exactly as invoke calls it (arguments, order);
//   3. the engine's execute(L, pa, pb) through the f the function object holds (the checked ILT thunk) - null pointers
//      included, as stock passes them;
//   4. stack [result]. Stock's second GC check (end of its lua_call) cannot step here: nothing allocated since the first
//      check, which did not step (totalbytes and GCthreshold are unchanged).
//   If a get() fails (score < 0, e.g. `entity == point`), it does what stock does after the lookup: lua_insert +
//   lua_call of that closure (the engine's error). No step allocates; the GC sees the same totals, stack tops and
//   CallInfo at the same 2 points as in stock, so GC steps (and finalizers) run exactly where they ran.
//   "Stock's continuation" (after a step, or a failed get()) is dispatch_operator's own code after its lua_gettable:
//   lua_insert(L, 1); upvalue 2 read again (true: lua_remove(L, 3) and one argument); lua_call(f, nargs, 1).
// eq_fast=3 = 1 plus the calls whose first GC check is due (2026-12-05, census run 20261205_051853: 75 % of the server's
// == and 98 % of the client's took stock's continuation there, eq_fast_after_gc_step). Why a step is due so often: the
// engine closes Radiant's GC gate (lua_gc op 8, global_State byte +0x29) outside its Lua update and idle GC loop
// (ScriptHost enable_gc 0xC5B4B0, Simulation 0xC74010). luaC_step's first instruction tests that byte and returns
// (the original DLL 0x18000C550: cmp byte [g+29h],0 / jne ret; our lgc.c the same): no work, no GC hook, nothing
// written, GCthreshold left as is. So once a closed-gate tick allocated past the threshold, EVERY GC check is due and
// does nothing. Mode 3:
//   - due, gate closed: both of stock's checks are those no-ops; the call is answered like one with no step due
//     (eq_fast_gc_due_gate_closed). The gate's byte is found by the layout probe (the byte op 8 sets), which also
//     checks on its private state that a due GC check with the gate closed leaves the collector's state byte for byte
//     as it was, and steps with it open; not found -> every due call takes the next branch.
//   - due, gate open: the step runs as in stock (stack [a, b, "__eq", f]; finalizers may run Lua and engine code), then
//     the stack is [a, b, f] and everything stock's continuation depends on is read again: upvalue 2 still false, no
//     call / return hook, the depth / stack / CallInfo room of lua_call(f), a and b still luabind instances (the
//     engine's destroy_instance sets a finalized instance's metatable to nil), f's upvalue 1 still the engine's
//     function object, the holders. All hold -> the fast answer from that state (holders' get(), the operator), stack
//     [result], then stock's SECOND GC check (end of its lua_call): a step after a step happens when the collector is
//     in debt (GCthreshold = totalbytes), so it is done here too, with stock's stack [result]
//     (eq_fast_after_gc_step_fast). Anything changed -> stock's continuation (eq_fast_after_gc_step).
//     The stack / depth / CallInfo re-checks cannot fail after a step (a finalizer restores top and depth; the GC
//     only shrinks a stack or CallInfo array to twice what is in use) - kept as cheap guards.
// eq_fast=2 (verify): the fast answer is computed without touching the stack or the GC, then the engine's code runs and
// its answer is returned; disagreements are counted (summary.txt eq_fast_mismatches, hook.log). In this mode "fast"
// (eq_fast_fast / _entity / _point3) counts the fast answers computed and compared, per class. For mode 3 it also checks
// the calls whose first GC check is due with the gate closed: the engine's code must leave GCthreshold, totalbytes and
// the gate as they were (eq_fast_gc_verified / eq_fast_gc_mismatches); due calls with the gate open are counted
// (eq_fast_gc_due_gate_open). Modes 1 and 3 count the due calls by gate as well (sizing).
// install checks, byte for byte, every address the fast path relies on: the prologues (dispatch_operator,
// get_instance_value, entry_point, invoke, the operator), both ILT thunks (entry, operator), vtable slot 1, and the
// registration code that makes the values compared at run time (the "__eq" name and f stores, the function object's
// entry / vtable / f stores). A spec that differs stays off (the other one still goes).
// Counters: server Lua thread (plain), other threads (one plain set; the client thread). lb_census=1 on top: the census
// counts operators through g_census (installed by lb_census instead of its own hook on the same function).
// Fallback diagnostic (every mode >= 1): each == the engine answers (except a failed layout check) is also counted by
// (reason, arg 1's class_rep, the "__eq" value found raw in its environment: type / C function, and for a luabind
// function its function_object's vtable / entry / f / next). One table for the server Lua thread, one for the other
// threads (128 slots each, claimed with a CAS, class names copied at insertion); top 16 by count in summary.txt
// (eq_fast_diag_server_NN / eq_fast_diag_other_NN) and in hook.log once a minute, addresses as RVAs (stonehearthd.dll;
// lua+ / hook+ for those modules). It only reads (engine memory under SEH; a function_object only behind luabind's
// function tag), after classify and before the engine's code: nothing on the fast path, the stack untouched.
#pragma once
#include <cstdint>
#include <cstring>
#include <cstdio>
#include <intrin.h>   // _ReadWriteBarrier (the diagnostic report)

struct lua_State;
namespace eqf {

typedef int (*cfn_t)(lua_State*);
static const uint32_t kRvaOp = 0x10DA030, kRvaGiv = 0x10DA2C0;
static const uint8_t kPrologueOp[16] = { 0x48,0x89,0x5C,0x24,0x08, 0x48,0x89,0x6C,0x24,0x10, 0x48,0x89,0x74,0x24,0x18, 0x48 };
static const size_t kStolenOp = 10;                        // 2 x mov [rsp+x], reg (whole instructions, not RIP-relative)
static const uint8_t kPrologueGiv[16] = { 0x40,0x53, 0x48,0x83,0xEC,0x20, 0xBA,0x01,0x00,0x00,0x00, 0x48,0x8B,0xD9, 0xE8,0x6F };

// One engine operator. RVAs from the decompile and the disassembly; install checks every one of them byte for byte.
struct Spec {
    const char* name;
    uint32_t entryThunk;   // function_object::entry (+0x08) = the C function of the closure luabind pushed (ILT jmp)
    uint32_t entryFn;      // the thunk's target: function_object_impl<F, Sig, null_type>::entry_point
    uint32_t invokeFn;     // invoke<...>: scoring + the call (prologue checked)
    uint32_t vtable;       // function_object_impl<...> vtable (slot 1 = call -> callThunk)
    uint32_t callThunk;
    uint32_t execThunk;    // function_object::f (+0x48) as the registration stores it: the operator's ILT thunk (jmp exec);
                           // invoke calls it through that pointer, so does the fast path
    uint32_t exec;         // the operator: void (*)(lua_State*, T&, T&) - pushes the boolean (prologue checked)
    uint32_t classId;      // registered_class<T>::id (a global, read at every call as invoke reads it)
    uint32_t regFLea;      // "__eq" memfun_registration: lea rax,[execThunk]; mov [rbx+18h],rax (11 bytes before: the name)
    uint32_t ctorLea;      // its register_'s function_object_impl: lea rcx,[entryThunk]; mov [rax+8],rcx; lea rcx,[vtable]
                           // (+11); mov [rax+48h],rsi (+0x3B: f = the registration's f)
    bool needNonConst;     // T& (Entity) does not match a const instance; T const& (Point3) matches either
    uint8_t execPrologue[16];
};
static const uint8_t kEntryPrologue[16] = { 0x48,0x89,0x4C,0x24,0x08, 0x53, 0x56, 0x57, 0x48,0x81,0xEC,0xB0,0x00,0x00,0x00, 0x48 };
static const uint8_t kInvokePrologue[16] = { 0x48,0x8B,0xC4, 0x48,0x89,0x58,0x08, 0x4C,0x89,0x48,0x20, 0x48,0x89,0x50,0x10, 0x55 };
static const uint32_t kRvaEqName = 0x1C1A140;              // "__eq" (.rdata), the name both registrations store
static const uint32_t kRvaFunctionTag = 0x39628F8;         // &luabind::detail::function_tag (upvalue 2 of every luabind function)
static const int kSpecCount = 2;
static const Spec kSpec[kSpecCount] = {
    { "Entity", 0x884CE, 0x166DDF0, 0x16667C0, 0x1D4BD00, 0x4A31D, 0x743F2, 0x166E8C0, 0x2627FB0, 0x16609BB, 0x16681F5, true,
      { 0x40,0x53, 0x48,0x83,0xEC,0x20, 0x48,0x8B,0xC2, 0x48,0x8B,0xD9, 0x48,0x8B,0xC8, 0x49 } },
    { "Point3", 0x2A08B, 0x9AB200, 0x9823B0, 0x1C25168, 0x77EEE, 0x4F47B, 0x9B4BC0, 0x262AAD0, 0x96439B, 0x98C855, false,
      { 0xF2,0x0F,0x10,0x02, 0x66,0x41,0x0F,0x2E,0x00, 0x7A,0x2A, 0x75,0x28, 0xF2,0x0F,0x10 } },
};
// luabind layouts (engine build; docs\luabind_dispatch.md, lbd_cache.h)
static const int kFoEntry = 0x08, kFoNext = 0x30, kFoF = 0x48;   // function_object_impl: +0 vtable, +8 entry, +0x30 next, +0x48 f
static const int kRepHolder = 0x00, kRepCrep = 0x28;               // object_rep: +0 instance_holder*, +0x28 class_rep*
static const int kHolderConst = 0x08, kCrepCasts = 0x78;           // instance_holder +8 pointee_const; class_rep +0x78 cast graph
// lua_State (x64; the original lua-5.1.5.dll and our build alike): +0x10 top, +0x18 base, +0x20 l_G, +0x28 ci,
// +0x38 stack_last, +0x40 stack, +0x48 end_ci, +0x50 base_ci, +0x60 nCcalls (unsigned short), +0x62 hookmask.
// LUAI_MAXCCALLS 200, LUA_MINSTACK 20. CallInfo (40 bytes): +0 base, +8 func.
static const int kLTop = 0x10, kLBase = 0x18, kLG = 0x20, kLCi = 0x28, kLStackLast = 0x38, kLStack = 0x40, kLEndCi = 0x48,
                 kLBaseCi = 0x50, kLnCcalls = 0x60, kLHookMask = 0x62, kCiFunc = 8, kCiSize = 40;
static const unsigned kMaxDepthFast = 198;                // stock's nested luaD_calls reach depth + 1 <= 199 < 200
static const ptrdiff_t kStockStackNeed = 24 * 16;          // stock grows the stack when stack_last - top <= 24 TValues
static const ptrdiff_t kMinStack = 20 * 16;                // LUA_MINSTACK: luaD_precall's luaD_checkstack for a C function
static const int kMaskCall = 1, kMaskRet = 2;
// Lua 5.1 objects (x64). Pointer fields sit at the same offsets in the original DLL and in our build; the byte fields
// after the GC header move by g_sh (0 original, 1 our build: one more header byte), measured by probe().
static const int T_NIL = 0, T_BOOL = 1, T_NUM = 3, T_STR = 4, T_TAB = 5, T_FUN = 6, T_UD = 7;
static const int kTv = 16, kTvTt = 8;                                         // TValue: value, int tt
static const int kNode = 40, kNodeKey = 16, kNodeKeyTt = 24, kNodeNext = 32;  // Node: value, key value, key tt, next
static const int kTabMeta = 16, kTabArray = 24, kTabNode = 32, kTabSizeArray = 56, kTabLsn = 11;   // lsizenode + g_sh
static const int kClIsC = 10, kClNup = 11, kClEnv = 24, kClF = 32, kClUpv = 40;                    // isC / nupvalues + g_sh
static const int kUdMeta = 16, kUdEnv = 24, kUdData = 40;                     // Udata; lua_touserdata = header + 40
static const int kTsHash = 12, kTsLen = 16, kTsData = 24;                     // TString
static const uint64_t kMaxLumem = ~(uint64_t)0 - 2;                           // MAX_LUMEM (lua_gc STOP)

enum Fb { FB_NONE, FB_OTHER_OP, FB_SHAPE, FB_HOOK, FB_DEPTH, FB_STACK, FB_NOT_INSTANCE, FB_INDEX, FB_NO_EQ, FB_NOT_ENGINE,
          FB_OVERLOAD, FB_ARG2, FB_HOLDER, FB_CONST, FB_FAULT, FB_LAYOUT, FB_COUNT };
static const char* const kFbName[FB_COUNT] = { "", "other_operator", "shape", "hook", "depth", "stack_growth", "not_instance",
                                               "index_changed", "no_eq_in_class", "not_engine_eq", "overloaded",
                                               "arg2_not_instance", "no_holder", "const", "fault", "layout" };

// ---- lua-5.1.5.dll API (the GC step, stock's continuation, verify mode and the layout probe) -----------------------------
typedef int (*l_int_t)(lua_State*);
typedef void (*l_settop_t)(lua_State*, int);
typedef int (*l_type_t)(lua_State*, int);
typedef const char* (*l_tolstring_t)(lua_State*, int, size_t*);
typedef void (*l_pushlstring_t)(lua_State*, const char*, size_t);
typedef void (*l_idx_t)(lua_State*, int);
typedef void (*l_call_t)(lua_State*, int, int);
typedef lua_State* (*l_newstate_t)();
typedef void (*l_close_t)(lua_State*);
typedef void (*l_createtable_t)(lua_State*, int, int);
typedef void (*l_pushcclosure_t)(lua_State*, cfn_t, int);
typedef const void* (*l_topointer_t)(lua_State*, int);
typedef int (*l_setmeta_t)(lua_State*, int);
typedef void (*l_rawseti_t)(lua_State*, int, int);
typedef void (*l_pushnumber_t)(lua_State*, double);
typedef void* (*l_newuserdata_t)(lua_State*, size_t);
typedef lua_State* (*l_newthread_t)(lua_State*);
typedef int (*l_gc_t)(lua_State*, int, int);
typedef void (*l_hook_t)(lua_State*, void*);
typedef int (*l_sethook_t)(lua_State*, l_hook_t, int, int);
static l_settop_t p_settop; static l_type_t p_type, p_toboolean; static l_tolstring_t p_tolstring;
static l_pushlstring_t p_pushlstring; static l_idx_t p_insert, p_remove, p_getfenv, p_pushboolean, p_rawset; static l_call_t p_call;
static l_int_t p_gettop; static l_newstate_t p_newstate; static l_close_t p_close; static l_createtable_t p_createtable;
static l_pushcclosure_t p_pushcclosure; static l_topointer_t p_topointer; static l_setmeta_t p_setmetatable, p_setfenv;
static l_rawseti_t p_rawseti; static l_pushnumber_t p_pushnumber; static l_newuserdata_t p_newuserdata;
static l_newthread_t p_newthread; static l_gc_t p_gc; static l_sethook_t p_sethook;

// ---- state -------------------------------------------------------------------------------------------------------------
struct Pair { void* p; int score; int pad; };              // std::pair<void*, int> (instance_holder::get's result)
typedef Pair* (*get_t)(void* holder, Pair* out, void* casts, uint64_t target);
typedef void (*exec_t)(lua_State*, void*, void*);
// gcstep: stock's continuation after the first GC check stepped (mode 1: every due call); dueClosed / dueOpen: due calls
// by gate; stepFast: mode 3, answered fast after a real step (also in fast[]); gcVerified / gcMismatch: verify mode,
// due with the gate closed, the engine's code left the GC counters alone / did not
struct Stats { uint64_t calls, eq, fast[kSpecCount], tail, gcstep, verified, mismatch, fb[FB_COUNT],
               dueClosed, dueOpen, stepFast, gcVerified, gcMismatch; };
static int g_mode;                                         // 0 off, 1 on, 2 verify, 3 on + the calls whose GC check is due
static uint8_t* g_eng;
static volatile DWORD* g_srvTid;
static cfn_t g_opOrig;                                     // trampoline: the engine's dispatch_operator
static void (*volatile g_census)(lua_State*);             // lb_census's operator counter when both are on
static cfn_t g_giv;                                        // get_instance_value
static cfn_t g_entry[kSpecCount];                          // per spec: entry thunk (nullptr = spec off)
static uint64_t g_vtbl[kSpecCount], g_exec[kSpecCount];    // g_exec: the operator as the function object holds it (ILT thunk)
static volatile LONG g_layout;                             // 0 unchecked, 1 checking, 2 ok, -1 off (the engine answers)
static int g_sh;                                           // header shift of the byte fields (probe)
static int g_offThresh, g_offTotal;                        // global_State GCthreshold / totalbytes (probe)
static int g_offGate = -1;                                 // global_State GC gate byte (probe; -1: not found)
static uint32_t g_hIndex;                                  // Lua 5.1 string hash of "__index"
static uint32_t g_mod1[32];                                // main position of the number key 1 per lsizenode
static Stats g_srv, g_oth;

static inline bool on_server() { const DWORD t = g_srvTid ? *g_srvTid : 0; return t && GetCurrentThreadId() == t; }
template <class T> static inline T lfield(lua_State* L, int off) { return *(T const*)((const uint8_t*)L + off); }
template <class T> static inline T rd(const void* p, int off) { return *(T const*)((const uint8_t*)p + off); }
template <class T> static inline void lset(lua_State* L, int off, T v) { *(T*)((uint8_t*)L + off) = v; }

// ---- Lua 5.1 lookups (ltable.c), raw ---------------------------------------------------------------------------------------
static inline const uint8_t* node0(const uint8_t* t) { return rd<const uint8_t*>(t, kTabNode); }
static inline unsigned lsizenode(const uint8_t* t) { return t[kTabLsn + g_sh] & 31u; }
// luaH_getnum(t, 1): the array part if it has a slot, else hashnum(1.0) = node[0x3FF00000 % ((size - 1) | 1)] + chain
static inline const uint8_t* get_num1(const uint8_t* t) {
    if (rd<int>(t, kTabSizeArray) != 0) return rd<const uint8_t*>(t, kTabArray);
    const uint8_t* n = node0(t) + (size_t)g_mod1[lsizenode(t)] * kNode;
    do {
        if (rd<int>(n, kNodeKeyTt) == T_NUM && rd<double>(n, kNodeKey) == 1.0) return n;
        n = rd<const uint8_t*>(n, kNodeNext);
    } while (n);
    return nullptr;                                        // luaO_nilobject
}
// luaH_getstr(t, ts): node[hash & (size - 1)] + chain, keys compared by TString* (strings are interned)
static inline const uint8_t* get_str(const uint8_t* t, const uint8_t* ts) {
    const uint8_t* n = node0(t) + (size_t)(rd<uint32_t>(ts, kTsHash) & ((1u << lsizenode(t)) - 1)) * kNode;
    do {
        if (rd<int>(n, kNodeKeyTt) == T_STR && rd<const uint8_t*>(n, kNodeKey) == ts) return n;
        n = rd<const uint8_t*>(n, kNodeNext);
    } while (n);
    return nullptr;
}
// luaH_getstr(t, "__index") without the state's TString*: the one interned string with these 7 bytes
static inline const uint8_t* get_index(const uint8_t* t) {
    const uint8_t* n = node0(t) + (size_t)(g_hIndex & ((1u << lsizenode(t)) - 1)) * kNode;
    do {
        if (rd<int>(n, kNodeKeyTt) == T_STR) {
            const uint8_t* k = rd<const uint8_t*>(n, kNodeKey);
            if (rd<uint64_t>(k, kTsLen) == 7 && memcmp(k + kTsData, "__index", 7) == 0) return n;
        }
        n = rd<const uint8_t*>(n, kNodeNext);
    } while (n);
    return nullptr;
}
// lua_tocfunction(v) == f (f non-null): a C closure with that function
static inline bool is_cfn(const uint8_t* v, cfn_t f) {
    if (!v || rd<int>(v, kTvTt) != T_FUN) return false;
    const uint8_t* cl = rd<const uint8_t*>(v, 0);
    return cl[kClIsC + g_sh] && rd<cfn_t>(cl, kClF) == f;
}
// get_instance 0x10DA210 (lua_touserdata + metatable[1] is get_instance_value) on a full userdata
static inline uint8_t* instance(const uint8_t* v) {
    if (rd<int>(v, kTvTt) != T_UD) return nullptr;
    const uint8_t* u = rd<const uint8_t*>(v, 0);
    const uint8_t* mt = rd<const uint8_t*>(u, kUdMeta);
    if (!mt || !is_cfn(get_num1(mt), g_giv)) return nullptr;
    return (uint8_t*)u + kUdData;
}
static inline uint64_t mem_lim(lua_State* L, int off) { return rd<uint64_t>(lfield<const uint8_t*>(L, kLG), off); }
// luaC_checkGC's condition (lgc.h): a step is due
static inline bool gc_due(lua_State* L) { return mem_lim(L, g_offTotal) >= mem_lim(L, g_offThresh); }
// luaC_checkGC with a step due: lua_pushlstring checks before it pushes ("__eq" is an interned, fixed name: no allocation)
static inline void gc_step(lua_State* L) { p_pushlstring(L, "__eq", 4); p_settop(L, -2); }
// Radiant's GC gate is closed: luaC_step returns at once (see the file comment). false when the probe did not find it.
static inline bool gate_closed(lua_State* L) { return g_offGate >= 0 && lfield<const uint8_t*>(L, kLG)[g_offGate] != 0; }
// lua_toboolean(L, lua_upvalueindex(2)) of the running C closure (classify checked it has 2 upvalues)
static inline bool upvalue2_true(lua_State* L) {
    const uint8_t* cl = rd<const uint8_t*>(rd<const uint8_t*>(lfield<const uint8_t*>(L, kLCi), kCiFunc), 0);
    const uint8_t* up2 = cl + kClUpv + kTv;
    const int t = rd<int>(up2, kTvTt);
    return !(t == T_NIL || (t == T_BOOL && rd<int>(up2, 0) == 0));
}
// stock's continuation from [a, b, f] (dispatch_operator after its lua_gettable, the engine's code 0x10DA030):
// lua_insert(L, 1); lua_toboolean(upvalue 2) read again: true -> lua_remove(L, 3) and one argument; lua_call(f, nargs, 1)
static int stock_tail(lua_State* L) {
    p_insert(L, 1);
    if (upvalue2_true(L)) { p_remove(L, 3); p_call(L, 1, 1); }
    else p_call(L, 2, 1);
    return 1;
}

// ---- the layout probe (first call; a private lua_State, so the game's state and GC are not touched) ----------------------
static uint32_t str_hash(const char* s, size_t l) {      // lstring.c luaS_newlstr
    uint32_t h = (uint32_t)l;
    const size_t step = (l >> 5) + 1;
    for (size_t l1 = l; l1 >= step; l1 -= step) h = h ^ ((h << 5) + (h >> 2) + (uint8_t)s[l1 - 1]);
    return h;
}
static int probe_fn(lua_State*) { return 0; }
static const uint8_t* g_probeFunc; static const uint8_t* g_probeBase; static const uint8_t* g_probeCiBase; static unsigned g_probeDepth;
static int probe_frame(lua_State* L) {
    const uint8_t* ci = lfield<const uint8_t*>(L, kLCi);
    g_probeFunc = rd<const uint8_t*>(rd<const uint8_t*>(ci, kCiFunc), 0);
    g_probeCiBase = rd<const uint8_t*>(ci, 0); g_probeBase = lfield<const uint8_t*>(L, kLBase);
    g_probeDepth = lfield<uint16_t>(L, kLnCcalls);
    return 0;
}
static void probe_hook(lua_State*, void*) {}
static bool probe_tables(lua_State* T, const uint8_t* tsEq) {
    static const int kSizes[] = { 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 12, 15, 16, 17, 31, 32, 33, 63, 64, 100, 257 };
    for (int na = 0; na <= 2; na += 2)
        for (int sz : kSizes) {
            p_createtable(T, na, sz);
            for (int i = 0; i < sz; i++) {                 // other keys: strings, integers, fractions
                char key[16]; _snprintf_s(key, sizeof key, _TRUNCATE, "k%d", i);
                if (i % 3 == 0) p_pushlstring(T, key, strlen(key));
                else p_pushnumber(T, i % 3 == 1 ? (double)(i + 2) : i + 0.5);
                p_pushnumber(T, i); p_rawset(T, -3);
            }
            const uint8_t* t = (const uint8_t*)p_topointer(T, -1);
            const uint8_t* v1 = get_num1(t); const uint8_t* vi = get_index(t); const uint8_t* ve = get_str(t, tsEq);
            if ((v1 && rd<int>(v1, kTvTt) != T_NIL) || (vi && rd<int>(vi, kTvTt) != T_NIL) || (ve && rd<int>(ve, kTvTt) != T_NIL)) return false;
            const void* f[3];
            for (int j = 0; j < 3; j++) { p_pushcclosure(T, probe_fn, 0); f[j] = p_topointer(T, -1); }
            p_pushlstring(T, "__eq", 4); p_insert(T, -2); p_rawset(T, -5);       // t.__eq = f[2]
            p_pushlstring(T, "__index", 7); p_insert(T, -2); p_rawset(T, -4);    // t.__index = f[1]
            p_rawseti(T, -2, 1);                                                // t[1] = f[0]
            t = (const uint8_t*)p_topointer(T, -1);
            v1 = get_num1(t); vi = get_index(t); ve = get_str(t, tsEq);
            if (!v1 || !vi || !ve || rd<int>(v1, kTvTt) != T_FUN || rd<int>(vi, kTvTt) != T_FUN || rd<int>(ve, kTvTt) != T_FUN
                || rd<const void*>(v1, 0) != f[0] || rd<const void*>(vi, 0) != f[1] || rd<const void*>(ve, 0) != f[2]
                || !is_cfn(v1, probe_fn))
                return false;
            p_settop(T, -2);
        }
    return true;
}
// Radiant's GC gate on the private state T: with a GC step due (lua_gc RESTART: GCthreshold = totalbytes), the one byte
// of global_State (before GCthreshold) that lua_gc(L, 8, 1) sets to 1 and lua_gc(L, 8, 0) back to 0; with it closed, a
// GC check (lua_pushlstring of an interned name) leaves global_State through gcdept byte for byte as it was (luaC_step
// returned at once); opened, the same check steps (so the probe is not blind). A 64K-slot table on the stack keeps that
// one step short of atomic(): its traversal alone (1 MB) is more than any step's budget (GCSTEPSIZE / 100 x stepmul), so
// the private collector only starts a cycle (no pause statistics for it). The offset, or -1.
static int probe_gate(lua_State* T) {
    const uint8_t* g = lfield<const uint8_t*>(T, kLG);
    const int span = g_offTotal + 24;                      // ... GCthreshold, totalbytes, estimate, gcdept
    uint8_t s0[0x200], s1[0x200];
    if (span > (int)sizeof s0) return -1;
    p_gc(T, 0, 0);                                         // STOP: no step while the table is made
    p_createtable(T, 1 << 16, 0);
    p_gc(T, 1, 0);                                         // RESTART: a step is due
    int at = -1;
    bool ok = gc_due(T);
    if (ok) {
        memcpy(s0, g, span);
        p_gc(T, 8, 1);
        memcpy(s1, g, span);
        int n = 0;
        for (int o = 0; o < g_offThresh; o++) if (s0[o] != s1[o]) { at = o; n++; }
        ok = n == 1 && s0[at] == 0 && s1[at] == 1 && memcmp(s0 + g_offThresh, s1 + g_offThresh, span - g_offThresh) == 0;
        if (ok) {
            p_pushlstring(T, "__eq", 4); p_settop(T, -2);  // closed: nothing at all
            ok = memcmp(s1, g, span) == 0 && gc_due(T);
        }
        p_gc(T, 8, 0);
        if (ok) {
            ok = g[at] == 0;
            memcpy(s0, g, span);
            p_pushlstring(T, "__eq", 4); p_settop(T, -2);  // open: a step
            ok = ok && memcmp(s0, g, span) != 0;
        }
    }
    p_settop(T, -2);
    return ok ? at : -1;
}
static bool probe_state(lua_State* T) {
    // closure: C function + 2 upvalues (a table, true); the header shift from isC / nupvalues
    p_createtable(T, 0, 0);
    const void* u0 = p_topointer(T, -1);
    p_pushboolean(T, 1);
    p_pushcclosure(T, probe_fn, 2);
    const uint8_t* cl = (const uint8_t*)p_topointer(T, -1);
    if (cl[10] == 1 && cl[11] == 2) g_sh = 0; else if (cl[11] == 1 && cl[12] == 2) g_sh = 1; else return false;
    if (cl[8] != T_FUN || rd<cfn_t>(cl, kClF) != probe_fn || rd<const void*>(cl, kClUpv) != u0 || rd<int>(cl, kClUpv + kTvTt) != T_TAB
        || rd<int>(cl, kClUpv + kTv) != 1 || rd<int>(cl, kClUpv + kTv + kTvTt) != T_BOOL) return false;
    p_getfenv(T, -1);
    if (p_topointer(T, -1) != rd<const void*>(cl, kClEnv)) return false;
    p_settop(T, 0);
    // stack: top / base, TValues
    p_pushboolean(T, 0); p_pushnumber(T, 1.0); p_createtable(T, 0, 0);
    const uint8_t* base = lfield<const uint8_t*>(T, kLBase);
    if (lfield<const uint8_t*>(T, kLTop) - base != 3 * kTv || rd<int>(base, kTvTt) != T_BOOL || rd<int>(base, kTv + kTvTt) != T_NUM
        || rd<double>(base, kTv) != 1.0 || rd<int>(base, 2 * kTv + kTvTt) != T_TAB || rd<const void*>(base, 2 * kTv) != p_topointer(T, 3))
        return false;
    p_settop(T, 0);
    // a C call: CallInfo base / func, nCcalls
    const unsigned d0 = lfield<uint16_t>(T, kLnCcalls);
    p_pushcclosure(T, probe_frame, 0);
    const void* pf = p_topointer(T, -1);
    p_call(T, 0, 0);
    if (g_probeFunc != pf || g_probeCiBase != g_probeBase || g_probeDepth != d0 + 1) return false;
    // strings: hash, length, bytes
    p_pushlstring(T, "__index", 7);
    const uint8_t* tsIdx = (const uint8_t*)p_tolstring(T, -1, nullptr) - kTsData;
    p_pushlstring(T, "__eq", 4);
    const uint8_t* tsEq = (const uint8_t*)p_tolstring(T, -1, nullptr) - kTsData;
    g_hIndex = str_hash("__index", 7);
    if (tsIdx[8] != T_STR || rd<uint32_t>(tsIdx, kTsHash) != g_hIndex || rd<uint64_t>(tsIdx, kTsLen) != 7
        || rd<uint32_t>(tsEq, kTsHash) != str_hash("__eq", 4) || rd<uint64_t>(tsEq, kTsLen) != 4) return false;
    // tables: metatable, the number key 1 and the two string keys on tables of many sizes (array and hash parts)
    for (unsigned l = 0; l < 32; l++) g_mod1[l] = 0x3FF00000u % (((1u << l) - 1) | 1);   // hashnum(1.0): 0 + 0x3FF00000
    if (!probe_tables(T, tsEq)) return false;
    // userdata: metatable, environment
    p_settop(T, 0);
    const uint8_t* data = (const uint8_t*)p_newuserdata(T, 16);
    p_createtable(T, 0, 0); const void* mt = p_topointer(T, -1); p_setmetatable(T, 1);
    p_createtable(T, 0, 0); const void* env = p_topointer(T, -1); p_setfenv(T, 1);
    const uint8_t* u = data - kUdData;
    if (u[8] != T_UD || rd<const void*>(u, kUdMeta) != mt || rd<const void*>(u, kUdEnv) != env
        || rd<const void*>(lfield<const uint8_t*>(T, kLBase), 0) != u) return false;
    p_settop(T, 0);
    // hook mask
    p_sethook(T, probe_hook, kMaskCall | kMaskRet, 0);
    const uint8_t hm = lfield<uint8_t>(T, kLHookMask);
    p_sethook(T, nullptr, 0, 0);
    if (hm != (kMaskCall | kMaskRet) || lfield<uint8_t>(T, kLHookMask) != 0) return false;
    // global_State: shared by threads; GCthreshold right before totalbytes (lua_gc STOP / RESTART / COUNT, an allocation)
    const uint8_t* g = lfield<const uint8_t*>(T, kLG);
    if (lfield<const uint8_t*>(p_newthread(T), kLG) != g) return false;
    p_settop(T, 0);
    p_gc(T, 0, 0);
    const uint64_t tb = ((uint64_t)p_gc(T, 3, 0) << 10) + (uint64_t)p_gc(T, 4, 0);
    int at = -1, n = 0;
    for (int o = 0x20; o + 16 <= 0x100; o += 8) if (rd<uint64_t>(g, o) == kMaxLumem && rd<uint64_t>(g, o + 8) == tb) { at = o; n++; }
    if (n != 1) return false;
    p_createtable(T, 0, 8);
    const uint64_t tb2 = ((uint64_t)p_gc(T, 3, 0) << 10) + (uint64_t)p_gc(T, 4, 0);
    if (tb2 <= tb || rd<uint64_t>(g, at + 8) != tb2) return false;
    p_gc(T, 1, 0);
    if (rd<uint64_t>(g, at) != tb2) return false;
    g_offThresh = at; g_offTotal = at + 8;
    g_offGate = probe_gate(T);                             // (optional: not found -> mode 3 steps every due call as stock)
    return true;
}
static bool probe() {
    lua_State* T = p_newstate();
    if (!T) return false;
    const bool ok = probe_state(T);
    p_close(T);
    return ok;
}
// the game's state at the first call: a C function's frame
static bool frame_ok(lua_State* L) {
    const uint8_t* top = lfield<const uint8_t*>(L, kLTop); const uint8_t* base = lfield<const uint8_t*>(L, kLBase);
    const uint8_t* stack = lfield<const uint8_t*>(L, kLStack); const uint8_t* last = lfield<const uint8_t*>(L, kLStackLast);
    const uint8_t* ci = lfield<const uint8_t*>(L, kLCi); const uint8_t* bci = lfield<const uint8_t*>(L, kLBaseCi);
    const uint8_t* eci = lfield<const uint8_t*>(L, kLEndCi);
    return stack < base && base <= top && top <= last && (top - base) % kTv == 0 && bci < ci && ci <= eci && (ci - bci) % kCiSize == 0
           && rd<const uint8_t*>(ci, 0) == base && rd<const uint8_t*>(ci, kCiFunc) == base - kTv && lfield<uint16_t>(L, kLnCcalls) >= 1;
}
static bool layout_ready(lua_State* L) {
    const LONG v = g_layout;
    if (v == 2) return true;
    if (v != 0 || InterlockedCompareExchange(&g_layout, 1, 0) != 0) return false;   // another thread checks: stock meanwhile
    const bool okProbe = probe(), okFrame = okProbe && frame_ok(L);
    g_layout = okFrame ? 2 : -1;
    if (okFrame) {
        char gate[64];
        if (g_offGate >= 0) _snprintf_s(gate, sizeof gate, _TRUNCATE, "GC gate byte +0x%X", g_offGate);
        else _snprintf_s(gate, sizeof gate, _TRUNCATE, "GC gate not found: due GC checks step as stock");
        logf("eq_fast: Lua layout checked (%s lua-5.1.5.dll; %s)", g_sh ? "our" : "the original", gate);
    }
    else logf("eq_fast: the Lua %s is not the one expected - the engine's code answers every ==", okProbe ? "stack frame" : "object layout");
    return okFrame;
}

// ---- the fast path ---------------------------------------------------------------------------------------------------------
// the engine-memory half: the function_object behind the closure and the two holders (read-only, faults caught)
static int engine_side(int k, const uint8_t* fud, const uint8_t* r1, const uint8_t* r2) {
    __try {
        const uint8_t* fo = *(const uint8_t* const*)fud;
        if (!fo || *(const uint64_t*)fo != g_vtbl[k] || *(const uint64_t*)(fo + kFoEntry) != (uint64_t)g_entry[k]
            || *(const uint64_t*)(fo + kFoF) != g_exec[k]) return FB_NOT_ENGINE;
        if (*(const uint64_t*)(fo + kFoNext)) return FB_OVERLOAD;
        const uint8_t* h1 = *(const uint8_t* const*)(r1 + kRepHolder);
        const uint8_t* h2 = *(const uint8_t* const*)(r2 + kRepHolder);
        if (!h1 || !h2) return FB_HOLDER;
        if (kSpec[k].needNonConst && (h1[kHolderConst] || h2[kHolderConst])) return FB_CONST;
        if (!*(const uint8_t* const*)(r1 + kRepCrep) || !*(const uint8_t* const*)(r2 + kRepCrep)) return FB_HOLDER;
        return FB_NONE;
    } __except (GetExceptionCode() == EXCEPTION_ACCESS_VIOLATION ? EXCEPTION_EXECUTE_HANDLER : EXCEPTION_CONTINUE_SEARCH) {
        return FB_FAULT;
    }
}

struct Hit { int k; uint8_t* r1; uint8_t* r2; const uint8_t* eqName; const uint8_t* f; };   // f / eqName: TValues
// FB_NONE: the call is one eq_fast answers (Hit filled); reads only
static int classify(lua_State* L, Hit* h) {
    const uint8_t* ci = lfield<const uint8_t*>(L, kLCi);
    const uint8_t* cl = rd<const uint8_t*>(rd<const uint8_t*>(ci, kCiFunc), 0);   // the running C closure
    if (cl[kClNup + g_sh] < 2) return FB_SHAPE;
    const uint8_t* up1 = cl + kClUpv; const uint8_t* up2 = up1 + kTv;
    if (rd<int>(up1, kTvTt) != T_STR) return FB_OTHER_OP;
    const uint8_t* ts = rd<const uint8_t*>(up1, 0);
    if (rd<uint64_t>(ts, kTsLen) != 4 || memcmp(ts + kTsData, "__eq", 4) != 0) return FB_OTHER_OP;
    const int t2 = rd<int>(up2, kTvTt);
    if (!(t2 == T_NIL || (t2 == T_BOOL && rd<int>(up2, 0) == 0))) return FB_SHAPE;   // lua_toboolean(upvalue 2) is false
    const uint8_t* base = lfield<const uint8_t*>(L, kLBase);
    if (lfield<const uint8_t*>(L, kLTop) - base != 2 * kTv) return FB_SHAPE;
    if (lfield<uint8_t>(L, kLHookMask) & (kMaskCall | kMaskRet)) return FB_HOOK;
    const unsigned depth = lfield<uint16_t>(L, kLnCcalls);
    if (depth < 1 || depth > kMaxDepthFast) return FB_DEPTH;
    if (lfield<const uint8_t*>(L, kLStackLast) - lfield<const uint8_t*>(L, kLTop) <= kStockStackNeed
        || ci == lfield<const uint8_t*>(L, kLEndCi)) return FB_STACK;     // inc_ci grows the CallInfo array at ci == end_ci
    uint8_t* r1 = instance(base);
    if (!r1) return FB_NOT_INSTANCE;
    const uint8_t* u = r1 - kUdData;
    // gettable(a, "__eq"): luaT_gettmbyobj(a, TM_INDEX) is a raw get in a's metatable; stock calls it if it is a function
    if (!is_cfn(get_index(rd<const uint8_t*>(u, kUdMeta)), g_giv)) return FB_INDEX;
    // get_instance_value(a, "__eq"): rawget(environment, key); nil -> the environment's metatable (left to stock)
    const uint8_t* f = get_str(rd<const uint8_t*>(u, kUdEnv), ts);
    if (!f || rd<int>(f, kTvTt) == T_NIL) return FB_NO_EQ;
    int k = -1;
    for (int i = 0; i < kSpecCount; i++) if (g_entry[i] && is_cfn(f, g_entry[i])) k = i;
    if (k < 0) return FB_NOT_ENGINE;
    // upvalue 1 of f: the userdata holding the function_object* (entry_point reads it with lua_touserdata)
    const uint8_t* fcl = rd<const uint8_t*>(f, 0);
    if (fcl[kClNup + g_sh] < 1 || rd<int>(fcl + kClUpv, kTvTt) != T_UD) return FB_NOT_ENGINE;
    uint8_t* r2 = instance(base + kTv);
    if (!r2) return FB_ARG2;
    const int why = engine_side(k, rd<const uint8_t*>(fcl + kClUpv, 0) + kUdData, r1, r2);
    if (why != FB_NONE) return why;
    h->k = k; h->r1 = r1; h->r2 = r2; h->eqName = up1; h->f = f;
    return FB_NONE;
}

// the holder's own get(), as invoke calls it (cast graph of the instance's class_rep, registered_class<T>::id read now)
static inline void holder_get(int k, uint8_t* rep, Pair* out) {
    uint8_t* h = *(uint8_t**)(rep + kRepHolder);
    void* casts = *(void**)(*(uint8_t**)(rep + kRepCrep) + kCrepCasts);
    (*(get_t*)(*(uint8_t**)h + 8))(h, out, casts, *(const volatile uint64_t*)(g_eng + kSpec[k].classId));
}
static inline void copy_tv(uint8_t* dst, const uint8_t* src) { memcpy(dst, src, kTv); }

// mode 3, after a real GC step at stock's first check (finalizers may have run Lua and engine code), the stack being
// [a, b, f]: FB_NONE when stock's continuation would do nothing the fast answer skips (h.r1 / h.r2 read again; h.f and
// h.eqName are not used any more: they pointed into tables a finalizer may have changed). Reads only.
static int after_step(lua_State* L, Hit& h) {
    if (upvalue2_true(L)) return FB_SHAPE;                 // stock: one argument + lua_remove(L, 3)
    if ((lfield<uint8_t>(L, kLHookMask) & (kMaskCall | kMaskRet)) != 0) return FB_HOOK;   // lua_call(f) would call them
    if (lfield<uint16_t>(L, kLnCcalls) - 1u >= kMaxDepthFast) return FB_DEPTH;            // (depth 1 .. 198)
    const uint8_t* base = lfield<const uint8_t*>(L, kLBase);
    const uint8_t* top = lfield<const uint8_t*>(L, kLTop);
    if (top != base + 3 * kTv) return FB_SHAPE;
    if (lfield<const uint8_t*>(L, kLStackLast) - top <= kMinStack || lfield<const uint8_t*>(L, kLCi) == lfield<const uint8_t*>(L, kLEndCi))
        return FB_STACK;                                   // lua_call(f): luaD_checkstack(LUA_MINSTACK), inc_ci
    uint8_t* r1 = instance(base);
    if (!r1) return FB_NOT_INSTANCE;
    uint8_t* r2 = instance(base + kTv);
    if (!r2) return FB_ARG2;
    const uint8_t* f = base + 2 * kTv;                     // the closure stock calls (its C function cannot change)
    if (!is_cfn(f, g_entry[h.k])) return FB_NOT_ENGINE;
    const uint8_t* fcl = rd<const uint8_t*>(f, 0);
    if (fcl[kClNup + g_sh] < 1 || rd<int>(fcl + kClUpv, kTvTt) != T_UD) return FB_NOT_ENGINE;   // lua_setupvalue (C code)
    const int why = engine_side(h.k, rd<const uint8_t*>(fcl + kClUpv, 0) + kUdData, r1, r2);
    if (why != FB_NONE) return why;
    h.r1 = r1; h.r2 = r2;
    return FB_NONE;
}

// ---- fallback diagnostic (every mode): what the engine path met, per arg-1 class (see the file comment) ----------------
struct DiagKey {
    uint64_t crep;                                         // arg 1's class_rep (0: not a luabind instance)
    uint64_t fn;                                           // the "__eq" value's C function (C closures only)
    uint64_t vt, entry, f;                                 // its function_object (luabind functions only): +0, +0x08, +0x48
    uint8_t why;                                           // Fb
    uint8_t a1tt;                                          // arg 1's Lua type (0xFF: no argument)
    uint8_t vtt;                                           // the "__eq" value's Lua type (0xFF: not looked up)
    uint8_t kind;                                          // 0 -, 1 Lua function, 2 C closure, 3 luabind function (tagged)
    uint8_t next;                                          // function_object::next != null (an overload chain)
    uint8_t pad[3];
};
struct DiagSlot { volatile LONG64 tag; volatile LONG64 n; volatile LONG ready; DiagKey k; char cls[44]; };
static const int kDiagSlots = 128, kDiagProbe = 16, kDiagTop = 16;
struct DiagTable { DiagSlot s[kDiagSlots]; volatile LONG64 overflow, faults; };
static DiagTable g_dSrv, g_dOth;                            // server Lua thread / every other thread
static uint64_t g_engHi, g_luaLo, g_luaHi, g_hookLo, g_hookHi, g_fnTag;   // module ranges (output), &function_tag

static inline uint64_t dmix(uint64_t h, uint64_t v) { h ^= v + 0x9E3779B97F4A7C15ull + (h << 6) + (h >> 2); return h * 0xFF51AFD7ED558CCDull; }
// classify's reads again, keeping what they found. Lua objects: plain reads (the layout probe passed); engine memory (the
// class name, a function_object) under SEH, and a function_object only behind luabind's function tag (upvalue 2), as
// luabind's own add_overload tells its functions apart. false = an engine read faulted (the key keeps what was read).
static bool diag_read(lua_State* L, int why, DiagKey& k) {
    memset(&k, 0, sizeof k);
    k.why = (uint8_t)why; k.a1tt = 0xFF; k.vtt = 0xFF;
    __try {
        const uint8_t* base = lfield<const uint8_t*>(L, kLBase);
        if (lfield<const uint8_t*>(L, kLTop) - base < kTv) return true;
        k.a1tt = (uint8_t)rd<int>(base, kTvTt);
        const uint8_t* r1 = instance(base);
        if (!r1) return true;
        k.crep = rd<uint64_t>(r1, kRepCrep);
        const uint8_t* cl = rd<const uint8_t*>(rd<const uint8_t*>(lfield<const uint8_t*>(L, kLCi), kCiFunc), 0);
        if (cl[kClNup + g_sh] < 1 || rd<int>(cl + kClUpv, kTvTt) != T_STR) return true;   // no operator name
        const uint8_t* f = get_str(rd<const uint8_t*>(r1 - kUdData, kUdEnv), rd<const uint8_t*>(cl + kClUpv, 0));
        k.vtt = f ? (uint8_t)rd<int>(f, kTvTt) : (uint8_t)T_NIL;
        if (k.vtt != T_FUN) return true;
        const uint8_t* fcl = rd<const uint8_t*>(f, 0);
        if (!fcl[kClIsC + g_sh]) { k.kind = 1; return true; }
        k.kind = 2; k.fn = rd<uint64_t>(fcl, kClF);
        const uint8_t* u1 = fcl + kClUpv; const uint8_t* u2 = u1 + kTv;
        if (fcl[kClNup + g_sh] < 2 || rd<int>(u1, kTvTt) != T_UD || rd<int>(u2, kTvTt) != 2 /* LUA_TLIGHTUSERDATA */
            || rd<uint64_t>(u2, 0) != g_fnTag) return true;
        k.kind = 3;
        const uint8_t* fo = rd<const uint8_t*>(rd<const uint8_t*>(u1, 0) + kUdData, 0);
        if (!fo) return true;
        k.vt = rd<uint64_t>(fo, 0); k.entry = rd<uint64_t>(fo, kFoEntry); k.f = rd<uint64_t>(fo, kFoF);
        k.next = rd<uint64_t>(fo, kFoNext) ? 1 : 0;
        return true;
    } __except (GetExceptionCode() == EXCEPTION_ACCESS_VIOLATION ? EXCEPTION_EXECUTE_HANDLER : EXCEPTION_CONTINUE_SEARCH) {
        return false;
    }
}
static void diag_class(uint64_t crep, uint8_t a1tt, char* out, size_t cap) {   // class_rep +0x20: const char* name
    static const char* const kTn[] = { "nil", "boolean", "lightuserdata", "number", "string", "table", "function", "userdata", "thread" };
    if (!crep) { _snprintf_s(out, cap, _TRUNCATE, "<arg1 %s>", a1tt <= 8 ? kTn[a1tt] : a1tt == 0xFF ? "none" : "?"); return; }
    size_t i = 0;
    __try {
        const char* p = *(const char* const*)(crep + 0x20);
        for (; p && i + 1 < cap && p[i]; i++) out[i] = (p[i] < 0x20 || p[i] > 0x7E) ? '?' : p[i];
    } __except (GetExceptionCode() == EXCEPTION_ACCESS_VIOLATION ? EXCEPTION_EXECUTE_HANDLER : EXCEPTION_CONTINUE_SEARCH) { i = 0; }
    if (i) out[i] = 0; else _snprintf_s(out, cap, _TRUNCATE, "class_rep@%llx", (unsigned long long)crep);
}
static void diag(lua_State* L, int why, DiagTable& t) {
    DiagKey k;
    if (!diag_read(L, why, k)) InterlockedIncrement64(&t.faults);
    uint64_t tag = dmix(0x84222325CBF29CE4ull, (uint64_t)k.why | (uint64_t)k.a1tt << 8 | (uint64_t)k.vtt << 16 | (uint64_t)k.kind << 24
                                                | (uint64_t)k.next << 32);
    tag = dmix(dmix(dmix(dmix(dmix(tag, k.crep), k.fn), k.vt), k.entry), k.f);
    if (!tag) tag = 1;
    const uint32_t i0 = (uint32_t)(tag ^ (tag >> 32)) & (kDiagSlots - 1);
    for (int p = 0; p < kDiagProbe; p++) {
        DiagSlot& s = t.s[(i0 + p) & (kDiagSlots - 1)];
        LONG64 cur = s.tag;
        if (!cur) {
            cur = InterlockedCompareExchange64(&s.tag, (LONG64)tag, 0);
            if (!cur) {                                    // claimed: fill, then publish (the report reads ready slots)
                s.k = k; diag_class(k.crep, k.a1tt, s.cls, sizeof s.cls);
                InterlockedIncrement64(&s.n);
                InterlockedExchange(&s.ready, 1);
                return;
            }
        }
        if (cur == (LONG64)tag) { InterlockedIncrement64(&s.n); return; }   // (a 64-bit hash of the whole key)
    }
    InterlockedIncrement64(&t.overflow);
}
static void diag_addr(char* out, size_t cap, uint64_t a) {
    if (!a) _snprintf_s(out, cap, _TRUNCATE, "-");
    else if (g_eng && a >= (uint64_t)g_eng && a < g_engHi) _snprintf_s(out, cap, _TRUNCATE, "0x%llX", (unsigned long long)(a - (uint64_t)g_eng));
    else if (a >= g_luaLo && a < g_luaHi) _snprintf_s(out, cap, _TRUNCATE, "lua+0x%llX", (unsigned long long)(a - g_luaLo));
    else if (a >= g_hookLo && a < g_hookHi) _snprintf_s(out, cap, _TRUNCATE, "hook+0x%llX", (unsigned long long)(a - g_hookLo));
    else _snprintf_s(out, cap, _TRUNCATE, "abs:%llX", (unsigned long long)a);
}
struct DiagRow { uint64_t n; DiagKey k; char cls[44]; };
static int diag_top(const DiagTable& t, DiagRow* rows) {   // the kDiagTop largest published slots, largest first
    int m = 0;
    for (int i = 0; i < kDiagSlots; i++) {
        const DiagSlot& s = t.s[i];
        if (!s.ready) continue;
        _ReadWriteBarrier();
        DiagRow r; r.n = (uint64_t)s.n; r.k = s.k; memcpy(r.cls, s.cls, sizeof r.cls); r.cls[sizeof r.cls - 1] = 0;
        int j;
        if (m < kDiagTop) j = m++;
        else if (r.n > rows[kDiagTop - 1].n) j = kDiagTop - 1;   // replaces the smallest
        else continue;
        for (; j > 0 && rows[j - 1].n < r.n; j--) rows[j] = rows[j - 1];
        rows[j] = r;
    }
    return m;
}
static void diag_line(char* out, size_t cap, const DiagRow& r) {   // count, reason, class, "__eq" value, its function
    static const char* const kKind[] = { "", "lua_function", "c_function", "luabind_function" };
    char val[24], fn[32], vt[32], en[32], f[32];
    if (r.k.vtt == 0xFF) _snprintf_s(val, sizeof val, _TRUNCATE, "not_looked_up");
    else if (r.k.vtt == T_NIL) _snprintf_s(val, sizeof val, _TRUNCATE, "nil");
    else if (r.k.vtt == T_FUN) _snprintf_s(val, sizeof val, _TRUNCATE, "%s", kKind[r.k.kind & 3]);
    else _snprintf_s(val, sizeof val, _TRUNCATE, "lua_type_%u", (unsigned)r.k.vtt);
    diag_addr(fn, sizeof fn, r.k.fn); diag_addr(vt, sizeof vt, r.k.vt); diag_addr(en, sizeof en, r.k.entry); diag_addr(f, sizeof f, r.k.f);
    _snprintf_s(out, cap, _TRUNCATE, "%llu\t%s\t%s\t%s\tfn=%s\tvt=%s\tentry=%s\tf=%s\tnext=%u", (unsigned long long)r.n,
                r.k.why < FB_COUNT ? kFbName[r.k.why] : "?", r.cls, val, fn, vt, en, f, (unsigned)r.k.next);
}
static int diag_used(const DiagTable& t) { int n = 0; for (int i = 0; i < kDiagSlots; i++) n += t.s[i].ready ? 1 : 0; return n; }

static int verify(lua_State* L, Stats& s, const Hit& h) {
    // the GC at stock's first check point (nothing before it allocates): due with the gate closed -> for a fast answer
    // the engine's code must leave GCthreshold, totalbytes and the gate as they are (what mode 3 relies on)
    const bool due = gc_due(L), closed = due && gate_closed(L);
    if (due) { if (closed) s.dueClosed++; else s.dueOpen++; }
    const uint8_t* g = lfield<const uint8_t*>(L, kLG);
    const uint64_t th0 = rd<uint64_t>(g, g_offThresh), tb0 = rd<uint64_t>(g, g_offTotal);
    Pair a = {}, b = {};
    holder_get(h.k, h.r1, &a); holder_get(h.k, h.r2, &b);
    int mine = -1;
    if (a.score >= 0 && b.score >= 0) {
        ((exec_t)g_exec[h.k])(L, a.p, b.p);                // pushes a boolean (no GC check)
        mine = p_toboolean(L, -1);
        p_settop(L, 2);
        s.fast[h.k]++;                                     // verify mode: fast answers computed (and compared below)
    } else s.tail++;
    const int r = g_opOrig(L);                             // the engine's answer is the one returned
    s.verified++;
    if (mine >= 0 && (r != 1 || p_type(L, -1) != T_BOOL || p_toboolean(L, -1) != mine)) s.mismatch++;
    if (closed && mine >= 0) {
        if (rd<uint64_t>(g, g_offThresh) != th0 || rd<uint64_t>(g, g_offTotal) != tb0 || !gate_closed(L)) s.gcMismatch++;
        else s.gcVerified++;
    }
    return r;
}

// the fast answer from [a, b] (after a step: [a, b, f]): the holders' get() as invoke calls them; a failed one -> stock's
// continuation (the engine's error path); else the engine's operator and [result]. afterStep: stock's first GC check
// stepped, so its second one (end of its lua_call(f), stack [result]) is done here as well.
static int answer(lua_State* L, Stats& s, const Hit& h, bool afterStep) {
    Pair a = {}, b = {};
    holder_get(h.k, h.r1, &a);
    holder_get(h.k, h.r2, &b);
    if (a.score < 0 || b.score < 0) {                      // stock's error path: the engine's closure itself
        s.tail++;
        uint8_t* base = lfield<uint8_t*>(L, kLBase);
        if (!afterStep) copy_tv(base + 2 * kTv, h.f);      // (after a step f is there already)
        lset<uint8_t*>(L, kLTop, base + 3 * kTv);          // [a, b, f]
        return stock_tail(L);
    }
    ((exec_t)g_exec[h.k])(L, a.p, b.p);                    // the engine's operator pushes the boolean: [a, b, result]
    uint8_t* base = lfield<uint8_t*>(L, kLBase);
    copy_tv(base, lfield<uint8_t*>(L, kLTop) - kTv);
    lset<uint8_t*>(L, kLTop, base + kTv);                  // [result], as stock's lua_call leaves it
    s.fast[h.k]++;
    if (afterStep) {                                       // stock's second GC check: after a step it can step again
        s.stepFast++;                                      // (GC in debt: luaC_step set GCthreshold = totalbytes)
        if (gc_due(L)) gc_step(L);
    }
    // (no step at the first check: the second cannot step, nothing allocates between and the counters are unchanged)
    return 1;
}

static int hk_op(lua_State* L) {
    if (g_census) g_census(L);                             // lb_census (counts, stack unchanged)
    const bool srv = on_server();
    Stats& s = srv ? g_srv : g_oth;
    s.calls++;
    if (!layout_ready(L)) { s.fb[FB_LAYOUT]++; return g_opOrig(L); }
    Hit h;
    const int why = classify(L, &h);
    if (why != FB_OTHER_OP) s.eq++;
    if (why != FB_NONE) {
        s.fb[why]++;
        if (why != FB_OTHER_OP) diag(L, why, srv ? g_dSrv : g_dOth);   // reads only; the engine's code then runs as is
        return g_opOrig(L);
    }
    if (g_mode == 2) return verify(L, s, h);
    if (gc_due(L)) {                                       // stock's first GC check, with its stack [a, b, "__eq", f]
        const bool closed = gate_closed(L);
        if (closed) s.dueClosed++; else s.dueOpen++;
        if (closed && g_mode >= 3) return answer(L, s, h, false);   // luaC_step returns at once: both checks do nothing
        uint8_t* base = lfield<uint8_t*>(L, kLBase);
        copy_tv(base + 2 * kTv, h.eqName); copy_tv(base + 3 * kTv, h.f);
        lset<uint8_t*>(L, kLTop, base + 4 * kTv);
        gc_step(L);                                        // the step (finalizers may run Lua code)
        base = lfield<uint8_t*>(L, kLBase);                // (the stack may have been reallocated)
        copy_tv(base + 2 * kTv, base + 3 * kTv);
        lset<uint8_t*>(L, kLTop, base + 3 * kTv);          // [a, b, f]: where stock's continuation starts
        if (g_mode >= 3 && after_step(L, h) == FB_NONE) return answer(L, s, h, true);
        s.gcstep++;
        return stock_tail(L);
    }
    return answer(L, s, h, false);
}

// ---- install -------------------------------------------------------------------------------------------------------------
static bool load_api(HMODULE lua) {
#define EQF_GET(p, n) *(FARPROC*)&p = GetProcAddress(lua, n); if (!p) return false;
    EQF_GET(p_settop, "lua_settop") EQF_GET(p_type, "lua_type") EQF_GET(p_toboolean, "lua_toboolean")
    EQF_GET(p_tolstring, "lua_tolstring") EQF_GET(p_pushlstring, "lua_pushlstring") EQF_GET(p_insert, "lua_insert") EQF_GET(p_remove, "lua_remove")
    EQF_GET(p_getfenv, "lua_getfenv") EQF_GET(p_pushboolean, "lua_pushboolean") EQF_GET(p_rawset, "lua_rawset")
    EQF_GET(p_call, "lua_call") EQF_GET(p_gettop, "lua_gettop") EQF_GET(p_newstate, "luaL_newstate") EQF_GET(p_close, "lua_close")
    EQF_GET(p_createtable, "lua_createtable") EQF_GET(p_pushcclosure, "lua_pushcclosure") EQF_GET(p_topointer, "lua_topointer")
    EQF_GET(p_setmetatable, "lua_setmetatable") EQF_GET(p_setfenv, "lua_setfenv") EQF_GET(p_rawseti, "lua_rawseti")
    EQF_GET(p_pushnumber, "lua_pushnumber") EQF_GET(p_newuserdata, "lua_newuserdata") EQF_GET(p_newthread, "lua_newthread")
    EQF_GET(p_gc, "lua_gc") EQF_GET(p_sethook, "lua_sethook")
#undef EQF_GET
    return true;
}
// jmp rel32 at `at` to `to`; lea <reg>,[rip + rel32] at `at` (48 8D modrm) to `to` (RVAs)
static inline bool jmp_to(const uint8_t* e, uint32_t at, uint32_t to) {
    return e[at] == 0xE9 && (int64_t)at + 5 + *(const int32_t*)(e + at + 1) == (int64_t)to;
}
static inline bool lea_to(const uint8_t* e, uint32_t at, uint8_t modrm, uint32_t to) {
    return e[at] == 0x48 && e[at + 1] == 0x8D && e[at + 2] == modrm && (int64_t)at + 7 + *(const int32_t*)(e + at + 3) == (int64_t)to;
}
// Every address the fast path relies on, byte for byte (a spec that differs stays off; the other one still goes).
static bool spec_ok(const uint8_t* e, const Spec& s) {
    static const uint8_t kMovName[4] = { 0x48,0x89,0x43,0x10 }, kMovF[4] = { 0x48,0x89,0x43,0x18 };   // mov [rbx+10h/18h],rax
    static const uint8_t kMovEntry[4] = { 0x48,0x89,0x48,0x08 }, kMovFoF[4] = { 0x48,0x89,0x70,0x48 };  // mov [rax+8],rcx / [rax+48h],rsi
    if (!jmp_to(e, s.entryThunk, s.entryFn) || !jmp_to(e, s.execThunk, s.exec)) return false;
    if (e[s.callThunk] != 0xE9) return false;
    if (memcmp(e + s.entryFn, kEntryPrologue, 16) != 0 || memcmp(e + s.invokeFn, kInvokePrologue, 16) != 0) return false;
    if (memcmp(e + s.exec, s.execPrologue, 16) != 0) return false;
    // the registration: name "__eq" and f = the operator's ILT thunk (what the function object's +0x48 receives)
    if (!lea_to(e, s.regFLea - 11, 0x05, kRvaEqName) || memcmp(e + s.regFLea - 4, kMovName, 4) != 0
        || memcmp(e + kRvaEqName, "__eq", 5) != 0) return false;
    if (!lea_to(e, s.regFLea, 0x05, s.execThunk) || memcmp(e + s.regFLea + 7, kMovF, 4) != 0) return false;
    // the function object: entry = the entry thunk, vtable, f = that registration's f
    if (!lea_to(e, s.ctorLea, 0x0D, s.entryThunk) || memcmp(e + s.ctorLea + 7, kMovEntry, 4) != 0
        || !lea_to(e, s.ctorLea + 11, 0x0D, s.vtable) || memcmp(e + s.ctorLea + 0x3B, kMovFoF, 4) != 0) return false;
    return *(const uint64_t*)(e + s.vtable + 8) == (uint64_t)(e + s.callThunk);   // vtable slot 1 (call), relocated
}
static uint64_t image_end(HMODULE m) {                     // base + SizeOfImage
    const uint8_t* b = (const uint8_t*)m;
    if (!b) return 0;
    return (uint64_t)b + ((const IMAGE_NT_HEADERS64*)(b + ((const IMAGE_DOS_HEADER*)b)->e_lfanew))->OptionalHeader.SizeOfImage;
}
static void install(HMODULE eng, HMODULE lua, int mode, volatile DWORD* serverTid) {
    if (mode <= 0) return;
    g_srvTid = serverTid;
    uint8_t* e = (uint8_t*)eng;
    if (!lua || !load_api(lua)) { logf("eq_fast: NOT applied (a lua-5.1.5.dll export is missing)"); return; }
    if (memcmp(e + kRvaGiv, kPrologueGiv, 16) != 0) { logf("eq_fast: NOT applied (get_instance_value 0x%X: engine bytes differ)", kRvaGiv); return; }
    char on[64] = "";
    for (int k = 0; k < kSpecCount; k++) {
        if (!spec_ok(e, kSpec[k])) { logf("eq_fast: %s NOT applied (engine bytes differ)", kSpec[k].name); continue; }
        g_entry[k] = (cfn_t)(e + kSpec[k].entryThunk);
        g_vtbl[k] = (uint64_t)(e + kSpec[k].vtable);
        g_exec[k] = (uint64_t)(e + kSpec[k].execThunk);  // the f the registration stores (compared, and called as invoke does)
        if (on[0]) strcat_s(on, ", ");
        strcat_s(on, kSpec[k].name);
    }
    if (!on[0]) { logf("eq_fast: NOT applied (no operator matched)"); return; }
    g_engHi = image_end(eng); g_luaLo = (uint64_t)lua; g_luaHi = image_end(lua); g_fnTag = (uint64_t)(e + kRvaFunctionTag);
    { HMODULE self = nullptr;
      if (GetModuleHandleExA(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT, (LPCSTR)&hk_op, &self))
          { g_hookLo = (uint64_t)self; g_hookHi = image_end(self); } }
    g_eng = e; g_giv = (cfn_t)(e + kRvaGiv); g_mode = mode;
    install_hook(e + kRvaOp, kPrologueOp, kStolenOp, (void*)hk_op, "eq_fast: luabind dispatch_operator", (void**)&g_opOrig);
    if (!g_opOrig) { g_mode = 0; logf("eq_fast: NOT applied (dispatch_operator 0x%X: hook failed)", kRvaOp); return; }
    logf("eq_fast (luabind == / ~= on engine classes without the class-table call and overload scoring; exact): ON (%s)%s",
         on, mode == 2 ? " - VERIFY: the engine's answer is used and compared"
             : mode >= 3 ? " + the calls whose GC check is due (gate closed: its no-op steps skipped; open: re-checked after the step)" : "");
}

// ---- output ------------------------------------------------------------------------------------------------------------
static uint64_t fb_total(const Stats& s) { uint64_t t = 0; for (int i = 2; i < FB_COUNT; i++) t += s.fb[i]; return t; }
static void summary(FILE* f, uint64_t gameTicks) {
    if (!g_mode) return;
    const Stats s = g_srv, o = g_oth;                      // racy copies (counters only)
    const double div = gameTicks ? (double)gameTicks : 1.0;
    const uint64_t fast = s.fast[0] + s.fast[1], ofast = o.fast[0] + o.fast[1];
    fprintf(f, "eq_fast\t%d\neq_fast_operator_calls\t%llu\neq_fast_eq_calls\t%llu\neq_fast_eq_per_tick\t%.2f\neq_fast_fast\t%llu\n"
               "eq_fast_fast_per_tick\t%.2f\neq_fast_entity\t%llu\neq_fast_point3\t%llu\neq_fast_after_gc_step\t%llu\n"
               "eq_fast_engine_error_path\t%llu\neq_fast_fallback\t%llu\neq_fast_verified\t%llu\neq_fast_mismatches\t%llu\n"
               "eq_fast_other_threads_eq\t%llu\neq_fast_other_threads_fast\t%llu\neq_fast_other_threads_verified\t%llu\n"
               "eq_fast_other_threads_mismatches\t%llu\n",
            g_mode, (unsigned long long)s.calls, (unsigned long long)s.eq, s.eq / div, (unsigned long long)fast, fast / div,
            (unsigned long long)s.fast[0], (unsigned long long)s.fast[1], (unsigned long long)s.gcstep, (unsigned long long)s.tail,
            (unsigned long long)fb_total(s), (unsigned long long)s.verified, (unsigned long long)s.mismatch,
            (unsigned long long)o.eq, (unsigned long long)ofast, (unsigned long long)o.verified, (unsigned long long)o.mismatch);
    // the first GC check due (by gate), mode 3's answers after a real step, verify mode's GC check (see the file comment)
    fprintf(f, "eq_fast_gc_gate_offset\t%d\neq_fast_gc_due_gate_closed\t%llu\neq_fast_gc_due_gate_open\t%llu\n"
               "eq_fast_after_gc_step_fast\t%llu\neq_fast_gc_verified\t%llu\neq_fast_gc_mismatches\t%llu\n"
               "eq_fast_other_threads_gc_due_gate_closed\t%llu\neq_fast_other_threads_gc_due_gate_open\t%llu\n"
               "eq_fast_other_threads_after_gc_step\t%llu\neq_fast_other_threads_after_gc_step_fast\t%llu\n"
               "eq_fast_other_threads_gc_verified\t%llu\neq_fast_other_threads_gc_mismatches\t%llu\n",
            g_offGate, (unsigned long long)s.dueClosed, (unsigned long long)s.dueOpen, (unsigned long long)s.stepFast,
            (unsigned long long)s.gcVerified, (unsigned long long)s.gcMismatch, (unsigned long long)o.dueClosed,
            (unsigned long long)o.dueOpen, (unsigned long long)o.gcstep, (unsigned long long)o.stepFast,
            (unsigned long long)o.gcVerified, (unsigned long long)o.gcMismatch);
    for (int i = 2; i < FB_COUNT; i++) fprintf(f, "eq_fast_fallback_%s\t%llu\n", kFbName[i], (unsigned long long)s.fb[i]);
    // the fallback diagnostic: count, reason, arg-1 class, "__eq" value, fn / vt / entry / f (RVAs), next
    DiagRow rows[kDiagTop];
    const DiagTable* tabs[2] = { &g_dSrv, &g_dOth };
    const char* names[2] = { "server", "other" };
    for (int t = 0; t < 2; t++) {
        const int n = diag_top(*tabs[t], rows);
        fprintf(f, "eq_fast_diag_%s_keys\t%d\neq_fast_diag_%s_overflow\t%llu\neq_fast_diag_%s_faults\t%llu\n", names[t], diag_used(*tabs[t]),
                names[t], (unsigned long long)tabs[t]->overflow, names[t], (unsigned long long)tabs[t]->faults);
        char line[400];
        for (int i = 0; i < n; i++) { diag_line(line, sizeof line, rows[i]); fprintf(f, "eq_fast_diag_%s_%02d\t%s\n", names[t], i + 1, line); }
    }
}
static void log_minute(uint64_t gameTicks) {
    if (!g_mode) return;
    const Stats s = g_srv;
    const double div = gameTicks ? (double)gameTicks : 1.0;
    char why[512] = ""; size_t w = 0;
    for (int i = 2; i < FB_COUNT; i++)
        if (s.fb[i] && w < sizeof(why) - 64)
            w += (size_t)_snprintf_s(why + w, sizeof(why) - w, _TRUNCATE, "%s%s %llu", w ? ", " : "", kFbName[i], (unsigned long long)s.fb[i]);
    logf("eq_fast%s (server thread): %llu == / ~= (%.0f per tick), %llu fast%s (Entity %llu, Point3 %llu), %llu after a GC step, "
         "%llu engine error path, %llu engine path%s%s%s; %llu verified, %llu MISMATCHES; other threads %llu fast, %llu verified, "
         "%llu mismatches; GC check due: gate closed %llu, open %llu, fast after a step %llu, GC verified %llu, GC MISMATCHES %llu "
         "(other threads: closed %llu, open %llu, fast after a step %llu, GC mismatches %llu)",
         g_mode == 2 ? " VERIFY" : g_mode >= 3 ? " (mode 3)" : "", (unsigned long long)s.eq, s.eq / div, (unsigned long long)(s.fast[0] + s.fast[1]),
         g_mode == 2 ? " answers computed and compared" : "",
         (unsigned long long)s.fast[0], (unsigned long long)s.fast[1], (unsigned long long)s.gcstep, (unsigned long long)s.tail,
         (unsigned long long)fb_total(s), w ? " (" : "", why, w ? ")" : "", (unsigned long long)s.verified,
         (unsigned long long)s.mismatch, (unsigned long long)(g_oth.fast[0] + g_oth.fast[1]), (unsigned long long)g_oth.verified,
         (unsigned long long)g_oth.mismatch, (unsigned long long)s.dueClosed, (unsigned long long)s.dueOpen,
         (unsigned long long)s.stepFast, (unsigned long long)s.gcVerified, (unsigned long long)s.gcMismatch,
         (unsigned long long)g_oth.dueClosed, (unsigned long long)g_oth.dueOpen, (unsigned long long)g_oth.stepFast,
         (unsigned long long)g_oth.gcMismatch);
    // the fallback diagnostic (top rows; summary.txt has the same as eq_fast_diag_*)
    DiagRow rows[kDiagTop];
    const DiagTable* tabs[2] = { &g_dSrv, &g_dOth };
    const char* names[2] = { "server thread", "other threads" };
    for (int t = 0; t < 2; t++) {
        const int n = diag_top(*tabs[t], rows);
        if (!n) continue;
        logf("eq_fast engine path by arg-1 class, %s (top %d of %d keys; overflow %llu, faults %llu): count, reason, class, "
             "\"__eq\" value, closure fn, function_object vtable / entry / f (RVAs in stonehearthd.dll), next",
             names[t], n, diag_used(*tabs[t]), (unsigned long long)tabs[t]->overflow, (unsigned long long)tabs[t]->faults);
        char line[400];
        for (int i = 0; i < n; i++) { diag_line(line, sizeof line, rows[i]); logf("  eq_fast fb %02d\t%s", i + 1, line); }
    }
}

}  // namespace eqf
