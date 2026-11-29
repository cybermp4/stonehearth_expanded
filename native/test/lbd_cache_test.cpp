// lbd_cache_test.cpp - offline test of the hook's luabind dispatch cache (native\hook\lbd_cache.h, docs\luabind_dispatch.md).
// A luabind emulation with the engine's layouts (function_object, invoke_context, object_rep, pointer_holder with real
// "luabind::detail::pointer_holder<P, void const>" RTTI names), luabind's overload chains (add_overload: newest = head,
// keepalive = previous closure), one entry_point per function object (each checks it was given its own object), luabind-like
// scoring and function objects freed at lua_close. Calls: classes with inheritance distance, const / null / unique_ptr
// holders, alive and expired weak_ptrs (stale dynamic_ptr), a dynamic offset that changes the winner, an expiry that
// changes the winner, numeric strings / enums, nil pointers, foreign userdata, recursion, C yields in coroutines, C++
// throws and Lua errors on alternate calls, a derived class chain continuing into its base chain, cast-graph epoch bumps.
// Three random call sequences run with the cache off (reference), then in verify mode (2) and active (1): two Lua states on
// two threads at once, one thread running a second state after closing its first (addresses reused), and a reporter
// thread writing the summary / chain table / timeline throughout. Checked: identical results (mode 2 also the overload
// trace and the scoring count), 0 mismatches on exact chains, the planted non-exact converter (table content, "neg")
// detected by verify and by mode 1's sampled check, scorings saved == overloads skipped, no slot refusals, no wrong entry.
// Usage: lbd_cache_test.exe <lua-5.1.5.dll> [calls]
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <cstdio>
#include <cstdint>
#include <cstdlib>
#include <climits>
#include <string>
#include <memory>
#include <stdexcept>
#include <array>
#include <utility>
#include <vector>
#include <algorithm>
#include <psapi.h>
#pragma comment(lib, "psapi.lib")

static int g_logs;
static void logf(const char* fmt, ...) { if (g_logs++ < 10) { va_list a; va_start(a, fmt); vprintf(fmt, a); va_end(a); printf("\n"); } }
struct Site { uint32_t rva; uint8_t expect[16]; uint8_t stolen; const char* name; };
static void* install_hook(uint8_t*, const uint8_t*, size_t, void*, const char*, void** = nullptr) { return nullptr; }
#include "../hook/lbd_cache.h"

typedef lua_State* (*newstate_t)();
typedef void (*openlibs_t)(lua_State*);
typedef int (*loadstring_t)(lua_State*, const char*);
typedef int (*pcall_t)(lua_State*, int, int, int);
typedef const char* (*tolstring_t)(lua_State*, int, size_t*);
typedef void (*pushcclosure_t)(lua_State*, int (*)(lua_State*), int);
typedef void (*setfield_t)(lua_State*, int, const char*);
typedef void (*getfield_t)(lua_State*, int, const char*);
typedef void* (*newuserdata_t)(lua_State*, size_t);
typedef int (*setmetatable_t)(lua_State*, int);
typedef double (*tonumber_t)(lua_State*, int);
typedef void (*pushnumber_t)(lua_State*, double);
typedef int (*error_t)(lua_State*, const char*, ...);
typedef int (*lerror_t)(lua_State*);
typedef void (*rawseti_t)(lua_State*, int, int);
typedef void (*pushstring_t)(lua_State*, const char*);
typedef void (*pushlightuserdata_t)(lua_State*, void*);
typedef void (*createtable_t)(lua_State*, int, int);
typedef int (*ref_t)(lua_State*, int);
typedef void (*pushvalue_t)(lua_State*, int);
typedef void (*settable_t)(lua_State*, int);
typedef void (*rawget_t)(lua_State*, int);
typedef int (*yield_t)(lua_State*, int);
typedef void (*call_t)(lua_State*, int, int);
typedef void (*close_t)(lua_State*);
typedef void (*pushnil_t)(lua_State*);
typedef void (*concat_t)(lua_State*, int);

static HMODULE g_lua;
#define F(t, n) static t n;
F(newstate_t, luaL_newstate) F(openlibs_t, luaL_openlibs) F(loadstring_t, luaL_loadstring) F(pcall_t, lua_pcall)
F(tolstring_t, lua_tolstring) F(pushcclosure_t, lua_pushcclosure) F(setfield_t, lua_setfield) F(getfield_t, lua_getfield)
F(newuserdata_t, lua_newuserdata) F(setmetatable_t, lua_setmetatable) F(tonumber_t, lua_tonumber) F(pushnumber_t, lua_pushnumber)
F(error_t, luaL_error) F(lerror_t, lua_error) F(rawseti_t, lua_rawseti) F(pushstring_t, lua_pushstring)
F(pushlightuserdata_t, lua_pushlightuserdata) F(createtable_t, lua_createtable) F(ref_t, luaL_ref) F(pushvalue_t, lua_pushvalue)
F(settable_t, lua_settable) F(rawget_t, lua_rawget) F(yield_t, lua_yield) F(call_t, lua_call) F(close_t, lua_close)
F(pushnil_t, lua_pushnil) F(concat_t, lua_concat)
#undef F
static const int REG = -10000, GLOBALS = -10002;

// ---------------- luabind emulation (engine layouts) ----------------
struct InvokeCtx { int best; const void* cand[10]; int idx; };                // best +0, candidates +8, candidate_index +0x58
static_assert(offsetof(InvokeCtx, idx) == 0x58, "invoke_context layout");
struct LbObject { lua_State* L; int ref; int tref; };                           // luabind::object (Radiant: + thread ref)
enum PKind { P_NUM, P_STR, P_ENUM, P_BOOL, P_OBJ, P_CLS, P_CLSREF, P_PTR, P_TABX };
struct Param { PKind k; int cls; };
// Function objects come from a LIFO free list, like the engine's pooled allocators, so a freed object's address is handed
// out again (the Windows heap randomizes its low-fragmentation buckets and would make reuse rare)
static SRWLOCK g_foPoolLock = SRWLOCK_INIT;
static std::vector<void*>* g_foPool;
static volatile LONG g_foDeleted;
struct FO {                                                                     // function_object
    static void* operator new(size_t n) {
        AcquireSRWLockExclusive(&g_foPoolLock);
        void* p = nullptr;
        if (g_foPool && !g_foPool->empty()) { p = g_foPool->back(); g_foPool->pop_back(); }
        ReleaseSRWLockExclusive(&g_foPoolLock);
        return p ? p : malloc(n < 512 ? 512 : n);
    }
    static void operator delete(void* p) {
        InterlockedIncrement(&g_foDeleted);
        AcquireSRWLockExclusive(&g_foPoolLock);
        if (!g_foPool) g_foPool = new std::vector<void*>();
        g_foPool->push_back(p);
        ReleaseSRWLockExclusive(&g_foPoolLock);
    }
    virtual ~FO() {}
    virtual int call(lua_State* L, InvokeCtx& ctx) const { return invoke(L, ctx); }
    virtual void format_signature(lua_State* L, const char*) const { lua_pushstring(L, sig.c_str()); }
    int (*entry)(lua_State*);
    std::string name;
    FO* next;
    LbObject keepalive;
    // the "f": what the overload does
    int id; int np; Param p[4]; int behaviour; std::string sig; int eid;
    int invoke(lua_State* L, InvokeCtx& ctx) const;
};
static_assert(offsetof(FO, entry) == 8 && offsetof(FO, name) == 0x10 && offsetof(FO, next) == 0x30 && offsetof(FO, keepalive) == 0x38, "function_object layout");
static int g_functionTag;                                                       // &function_tag
static int get_instance_value(lua_State*) { return 0; }                         // metatable[1] of every instance metatable

struct ClassRep { char pad[0x78]; void* casts; };
static ClassRep g_crepA, g_crepX;
namespace X_ns { struct A { virtual ~A() {} int a = 1; }; struct B : A { int b = 2; }; struct Xe { int x = 3; }; }
enum { ID_A = 1, ID_B = 2, ID_X = 3, ID_SP_A = 101, ID_WP_X = 103, ID_RAW_A = 111, ID_UP_A = 121 };
struct CastResult { void* p; int d; };
// luabind's cast: by (dynamic class, target, dynamic_ptr - ptr); here a non-zero offset makes the downcast to B fail
static CastResult do_cast(void* naked, uint64_t dyn, int target, intptr_t off) {
    if ((int)dyn == target) return off && target == ID_B ? CastResult{ nullptr, -1 } : CastResult{ naked, 0 };
    if (dyn == ID_B && target == ID_A) return { naked, 1 };
    return { nullptr, -1 };
}
namespace luabind { namespace detail {
struct instance_holder { virtual ~instance_holder() {} virtual CastResult get(void* casts, uint64_t target) const = 0; virtual void release() {} bool pconst; };
template <class P, class T> class pointer_holder : public instance_holder {
public:
    P p; void* weak; uint64_t dynamic_id; void* dynamic_ptr; int pid;
    CastResult get(void*, uint64_t target) const override {
        if ((int)target == pid) return { (void*)&p, 0 };
        void* naked = weak ? weak : naked_of(p);
        if (!naked) return { nullptr, 0 };
        return do_cast(naked, dynamic_id, (int)target, (char*)dynamic_ptr - (char*)naked);
    }
    template <class Q> static void* naked_of(const std::shared_ptr<Q>& s) { return s.get(); }
    template <class Q> static void* naked_of(const std::weak_ptr<Q>& w) { return w.lock().get(); }
    template <class Q> static void* naked_of(Q* q) { return q; }
    template <class Q> static void* naked_of(const std::unique_ptr<Q>& u) { return u.get(); }
};
} }
using luabind::detail::pointer_holder;
using luabind::detail::instance_holder;

// per-thread run state (two Lua states run on two threads at once)
static thread_local int t_alt;                  // throw / error on every other call (reset per run)
static thread_local int t_recurseRef = -2;
static thread_local std::string* t_trace;       // which overload ran, in order
static thread_local uint64_t t_scores;          // overload scorings (FO::invoke calls)
static thread_local int t_instMtRef, t_foreignMtRef, t_nextEid;
static volatile LONG g_wrongEntry;              // an entry_point ran with a function object that is not its own
static int score_param(lua_State* L, int i, const Param& p) {
    const int t = lbd::type(L, i);
    switch (p.k) {
    case P_NUM: return t == 3 ? 0 : -1;
    case P_STR: return t == 4 ? 0 : -1;
    case P_ENUM: return lbd::isnumber(L, i) ? 0 : -1;
    case P_BOOL: return t == 1 ? 0 : -1;
    case P_OBJ: return 0;
    case P_TABX: { if (t != 5) return -1; lua_getfield(L, i, "x"); const int r = lbd::type(L, -1) != 0 ? 0 : -1; lbd::settop(L, -2); return r; }
    case P_PTR: if (t == 0) return 0;   // fall through: nil pointer allowed
    case P_CLS: case P_CLSREF: {
        void* ud = lbd::touserdata(L, i);                                       // get_instance (as the engine's 0x10DA210)
        if (!ud || !lbd::getmetatable(L, i)) return -1;
        lbd::rawgeti(L, -1, 1);
        const bool lb = lbd::tocfunction(L, -1) == &get_instance_value;
        lbd::settop(L, -3);
        if (!lb) return -1;
        instance_holder* h = *(instance_holder**)ud;
        if (!h) return -1;
        if (p.k == P_CLSREF && h->pconst) return -1;                         // non-const T& needs a non-const instance
        const CastResult r = h->get(((ClassRep*)((void**)ud)[5])->casts, (uint64_t)p.cls);
        if (r.d < 0) return -1;
        return r.d + (p.k != P_CLSREF && !h->pconst ? 10 : 0);              // const T& from a non-const instance: +10
    }
    }
    return -1;
}
int FO::invoke(lua_State* L, InvokeCtx& ctx) const {
    t_scores++;
    const int args = lbd::gettop(L);
    int score = -1;
    if (args == np) {
        score = 0;
        for (int i = 0; i < np; i++) { const int s = score_param(L, i + 1, p[i]); if (s < 0) { score = -1; break; } score += s; }
    }
    if (score >= 0 && score < ctx.best) { ctx.best = score; ctx.cand[0] = this; ctx.idx = 1; }
    else if (score == ctx.best) { ctx.cand[ctx.idx++] = this; }
    int results = 0;
    if (next) results = next->call(L, ctx);
    if (score == ctx.best && ctx.idx == 1) {
        char b[64]; sprintf_s(b, "%s#%d;", name.c_str(), id); *t_trace += b;
        if ((behaviour == 1 || behaviour == 2) && (++t_alt & 1)) {             // learned on the other calls, then hit on a skip
            if (behaviour == 1) throw std::runtime_error("boom " + name);      // C++ exception -> entry_point -> lua_error
            return luaL_error(L, "lua error in %s#%d", name.c_str(), id);
        }
        if (behaviour == 3) { lbd::settop(L, 0); lua_pushnumber(L, id); return lua_yield(L, 1); }   // C yield
        if (behaviour == 4 && lua_tonumber(L, 1) > 0) {                        // recursion through Lua into the same chain
            lbd::rawgeti(L, REG, t_recurseRef); lua_pushnumber(L, lua_tonumber(L, 1) - 1); lua_call(L, 1, 1); return 1;
        }
        lua_pushnumber(L, id * 1000 + score);
        results = 1;
    }
    return results;
}
// one entry_point per function object (luabind: one per C++ signature type); each checks it got its own object
static int entry_common(lua_State* L, const FO* impl) {
    InvokeCtx ctx; ctx.best = INT_MAX; ctx.idx = 0;
    int results = 0; bool exc = false;
    try { results = impl->invoke(L, ctx); }
    catch (std::exception& e) { exc = true; lua_pushstring(L, e.what()); }
    catch (...) { exc = true; lua_pushstring(L, "Unknown C++ exception"); }
    if (exc) lua_error(L);
    if (ctx.idx != 1) {                                                         // format_error
        if (ctx.idx == 0) {
            lua_pushstring(L, "No matching overload found, candidates:\n"); int n = 1;
            for (const FO* f = impl; f; f = f->next) { f->format_signature(L, f->name.c_str()); lua_pushstring(L, "\n"); n += 2; }
            lua_concat(L, n);
        } else {
            lua_pushstring(L, "Ambiguous, candidates:\n"); int n = 1;
            for (int i = 0; i < ctx.idx; i++) { ((const FO*)ctx.cand[i])->format_signature(L, ""); lua_pushstring(L, "\n"); n += 2; }
            lua_concat(L, n);
        }
        lua_error(L);
    }
    return results;
}
template <int N> static int entry_n(lua_State* L) {
    const FO* impl = *(const FO**)lbd::touserdata(L, lbd::kUpvalue1);
    if (impl->eid != N) InterlockedIncrement(&g_wrongEntry);
    return entry_common(L, impl);
}
static const int kEntries = 48;
template <int... I> static constexpr std::array<int (*)(lua_State*), sizeof...(I)> make_entries(std::integer_sequence<int, I...>) { return { &entry_n<I>... }; }
static const std::array<int (*)(lua_State*), kEntries> g_entries = make_entries(std::make_integer_sequence<int, kEntries>());
static int fo_gc(lua_State* L) { delete *(FO**)lbd::touserdata(L, 1); return 0; }   // luabind: function objects die with the state
// make_function_aux + add_overload (luabind 0.9.1 semantics) with the hook's post-hook
static void def(lua_State* L, int ctxIdx, const char* name, FO* f) {
    f->eid = t_nextEid++ % kEntries;
    f->entry = g_entries[f->eid]; f->name = name; f->next = nullptr; f->keepalive = { nullptr, -2, -2 };
    FO** ud = (FO**)lua_newuserdata(L, sizeof(FO*)); *ud = f;
    lua_getfield(L, REG, "luabind.function"); lua_setmetatable(L, -2);
    lua_pushlightuserdata(L, &g_functionTag);
    lua_pushcclosure(L, f->entry, 2);
    lua_pushvalue(L, -1); LbObject fn = { L, luaL_ref(L, REG), -2 };            // the object `fn`
    lbd::settop(L, -2);
    lua_getfield(L, ctxIdx, name);                                              // add_overload(context, name, fn)
    if (lbd::iscfunction(L, -1) && lbd::getupvalue(L, -1, 2)) {
        const bool tag = lbd::touserdata(L, -1) == &g_functionTag; lbd::settop(L, -2);
        if (tag) { lbd::getupvalue(L, -1, 1); f->next = *(FO**)lbd::touserdata(L, -1); lbd::settop(L, -2);
                   lua_pushvalue(L, -1); f->keepalive = { L, luaL_ref(L, REG), -2 }; }
    }
    lbd::settop(L, -2);
    lbd::rawgeti(L, REG, fn.ref); lua_setfield(L, ctxIdx, name);
    if (lbd::g_mode) lbd::on_add_overload((uint64_t)&fn);
}
static FO* mk(int id, const char* sig, int behaviour, std::initializer_list<Param> ps) {
    FO* f = new FO(); f->id = id; f->np = (int)ps.size(); int i = 0; for (const Param& p : ps) f->p[i++] = p; f->behaviour = behaviour; f->sig = sig;
    return f;
}
// instances: new_obj(kind)
static std::weak_ptr<X_ns::Xe> g_deadWeak;
static void* g_staleX;                          // where the expired entity used to be (its holder keeps dynamic_ptr)
static int new_obj(lua_State* L) {
    const int kind = (int)lua_tonumber(L, 1);
    if (kind == 11) { lua_newuserdata(L, 16); return 1; }                       // userdata without a metatable
    void** ud = (void**)lua_newuserdata(L, 0x30); memset(ud, 0, 0x30);
    if (kind == 10) { lbd::rawgeti(L, REG, t_foreignMtRef); lua_setmetatable(L, -2); return 1; }
    instance_holder* h = nullptr; ClassRep* cr = &g_crepA;
    switch (kind) {
    case 1: case 3: { auto* p = new pointer_holder<std::shared_ptr<X_ns::A>, void const>(); p->p = std::make_shared<X_ns::A>(); p->weak = nullptr;
                      p->dynamic_id = ID_A; p->dynamic_ptr = p->p.get(); p->pid = ID_SP_A; p->pconst = kind == 3; h = p; break; }
    case 2: case 12: { auto* p = new pointer_holder<std::shared_ptr<X_ns::A>, void const>(); p->p = std::make_shared<X_ns::B>(); p->weak = nullptr;
              p->dynamic_id = ID_B; p->dynamic_ptr = (char*)p->p.get() + (kind == 12 ? 16 : 0); p->pid = ID_SP_A; p->pconst = false; h = p; break; }
    case 4: case 5: { static std::shared_ptr<X_ns::Xe> alive = std::make_shared<X_ns::Xe>();
                      auto* p = new pointer_holder<std::weak_ptr<X_ns::Xe>, void const>(); p->p = kind == 4 ? std::weak_ptr<X_ns::Xe>(alive) : g_deadWeak;
                      p->weak = nullptr; p->dynamic_id = ID_X; p->dynamic_ptr = kind == 4 ? alive.get() : g_staleX; p->pid = ID_WP_X; p->pconst = false;
                      h = p; cr = &g_crepX; break; }
    case 6: case 7: { auto* p = new pointer_holder<X_ns::A*, void const>(); p->p = kind == 6 ? new X_ns::A() : nullptr; p->weak = nullptr;
                      p->dynamic_id = ID_A; p->dynamic_ptr = p->p; p->pid = ID_RAW_A; p->pconst = false; h = p; break; }
    case 8: h = nullptr; break;
    case 9: { auto* p = new pointer_holder<std::unique_ptr<X_ns::A>, void const>(); p->p.reset(new X_ns::A()); p->weak = nullptr;
              p->dynamic_id = ID_A; p->dynamic_ptr = p->p.get(); p->pid = ID_UP_A; p->pconst = false; h = p; break; }
    }
    ud[0] = h; ud[5] = cr;
    lbd::rawgeti(L, REG, t_instMtRef); lua_setmetatable(L, -2);
    return 1;
}
static uint64_t dummy_cast_insert(void*, uint64_t, uint64_t, void*) { return 0; }
static int bump_epoch(lua_State*) { lbd::hk_cast_insert(nullptr, 0, 0, nullptr); return 0; }   // as a class registration would

static const char* kScript = R"LUA(
local api, D, B, N, seed = ...
local function rnd(n) seed = (seed * 16807) % 2147483647; return seed % n end
local pool = {}
for k = 1, 11 do pool[#pool + 1] = new_obj(k) end
for _, v in ipairs({ 1, 2.5, -3, "7", "12abc", "hello", "", true, false, {}, { x = 1 }, { y = 2 }, print }) do pool[#pool + 1] = v end
pool[#pool + 1] = coroutine.create(function() end)
pool[#pool + 1] = new_obj(12)     -- index 26: B with a non-zero dynamic offset
local NP = #pool + 1              -- index NP stands for nil
local names = { "f1", "f2", "f3", "f4", "f5", "f6", "f8", "neg", "rec", "off", "exp" }
-- half the calls are "typed": argument kinds drawn from one of the function's own shapes (pool index sets)
local set = { O = { 1, 2, 3, 4, 5, 6, 7, 8, 26 }, N = { 12, 13, 14 }, S = { 15, 16, 17, 18 }, B = { 19, 20 }, T = { 21, 22, 23 }, Z = { NP },
              Q = { 2, 26, 1 }, X = { 4, 5 } }
local shapes = { f1 = { "N", "O", "ON" }, f2 = { "NN", "S", "N" }, f3 = { "O" }, f4 = { "OS", "B", "SS", "TS" }, f5 = { "N", "O", "Z" },
                 f6 = { "S", "N", "O" }, f8 = { "N", "O", "S" }, neg = { "T", "O", "S" }, off = { "Q" }, exp = { "X" },
                 ["D.m"] = { "N", "O", "S" }, ["B.m"] = { "N", "O", "S" } }
local out = {}
for i = 1, N do
  if i % 5000 == 0 then bump_epoch() end
  local which = rnd(#names + 2)
  local f, label
  if which < #names then label = names[which + 1]; f = api[label]
  elseif which == #names then label = "D.m"; f = D.m
  else label = "B.m"; f = B.m end
  local n = rnd(4)
  local a = {}
  if shapes[label] and rnd(2) == 0 then
    local sh = shapes[label][rnd(#shapes[label]) + 1]
    n = #sh
    for j = 1, n do local s = set[sh:sub(j, j)]; local k = s[rnd(#s) + 1]; a[j] = k < NP and pool[k] or nil end
  else
    for j = 1, n do local k = rnd(NP) + 1; a[j] = k < NP and pool[k] or nil end
  end
  if label == "rec" then n = 1; a[1] = rnd(4) end
  local r
  if label == "f6" then
    local co = coroutine.create(function(...) return f(...) end)
    local ok1, y = coroutine.resume(co, unpack(a, 1, n))
    local ok2, z = coroutine.resume(co, "resumed")
    r = tostring(ok1) .. "/" .. tostring(y) .. "|" .. tostring(ok2) .. "/" .. tostring(z)
  else
    local ok, v = pcall(f, unpack(a, 1, n))
    r = tostring(ok) .. "/" .. tostring(v)
  end
  out[#out + 1] = label .. ":" .. r:gsub("\n", "\\n")
end
return table.concat(out, "\n")
)LUA";

struct RunResult { std::string out, trace; bool ok; uint64_t scores; std::vector<lbd::Chain*> chains; };
static RunResult run(int calls, int seed) {
    t_alt = 0; t_scores = 0; t_nextEid = seed;   // a different entry per object in every state
    RunResult rr; std::string trace; t_trace = &trace;
    size_t before = 0;
    AcquireSRWLockShared(&lbd::g_regLock); before = lbd::g_chains ? lbd::g_chains->size() : 0; ReleaseSRWLockShared(&lbd::g_regLock);
    lua_State* L = luaL_newstate();
    luaL_openlibs(L);
    lua_createtable(L, 0, 1); lua_pushcclosure(L, fo_gc, 0); lua_setfield(L, -2, "__gc"); lua_setfield(L, REG, "luabind.function");
    lua_createtable(L, 1, 0); lua_pushcclosure(L, get_instance_value, 0); lua_rawseti(L, -2, 1); t_instMtRef = luaL_ref(L, REG);
    lua_createtable(L, 1, 0); lua_pushnumber(L, 1); lua_rawseti(L, -2, 1); t_foreignMtRef = luaL_ref(L, REG);
    lua_pushcclosure(L, new_obj, 0); lua_setfield(L, GLOBALS, "new_obj");
    lua_pushcclosure(L, bump_epoch, 0); lua_setfield(L, GLOBALS, "bump_epoch");
    lua_createtable(L, 0, 8); const int api = lbd::gettop(L);
    const Param NUM{ P_NUM, 0 }, STR{ P_STR, 0 }, ENUM{ P_ENUM, 0 }, OBJ{ P_OBJ, 0 }, CA{ P_CLS, ID_A }, RA{ P_CLSREF, ID_A }, RB{ P_CLSREF, ID_B },
                CB{ P_CLS, ID_B }, SPA{ P_CLS, ID_SP_A }, WPX{ P_CLS, ID_WP_X }, CX{ P_CLS, ID_X }, RX{ P_CLSREF, ID_X }, PA{ P_PTR, ID_A },
                TX{ P_TABX, 0 }, BOOL{ P_BOOL, 0 };
    // registration order = luabind's: the last def is the head
    def(L, api, "f1", mk(1, "f1(number)", 0, { NUM }));
    def(L, api, "f1", mk(2, "f1(B&)", 0, { RB }));
    def(L, api, "f1", mk(3, "f1(A const&)", 0, { CA }));
    def(L, api, "f1", mk(4, "f1(A const&, number)", 0, { CA, NUM }));
    def(L, api, "f2", mk(1, "f2(number, number)", 0, { NUM, NUM }));
    def(L, api, "f2", mk(2, "f2(enum)", 0, { ENUM }));
    def(L, api, "f2", mk(3, "f2(string)", 0, { STR }));
    def(L, api, "f3", mk(1, "f3(weak_ptr<X>)", 0, { WPX }));
    def(L, api, "f3", mk(2, "f3(X const&)", 0, { CX }));
    def(L, api, "f3", mk(3, "f3(shared_ptr<A>)", 0, { SPA }));
    def(L, api, "f4", mk(1, "f4(A const&, string)", 0, { CA, STR }));
    def(L, api, "f4", mk(2, "f4(object, string)", 0, { OBJ, STR }));
    def(L, api, "f4", mk(3, "f4(bool)", 0, { BOOL }));
    def(L, api, "f5", mk(1, "f5(number)", 0, { NUM }));
    def(L, api, "f5", mk(2, "f5(A*)", 0, { PA }));
    def(L, api, "f5", mk(3, "f5(A&)", 0, { RA }));
    def(L, api, "f6", mk(1, "f6(string)", 0, { STR }));
    def(L, api, "f6", mk(2, "f6(number) yields", 3, { NUM }));
    def(L, api, "f6", mk(3, "f6(A const&)", 0, { CA }));
    def(L, api, "f8", mk(1, "f8(number) lua error", 2, { NUM }));
    def(L, api, "f8", mk(2, "f8(A const&) throws", 1, { CA }));
    def(L, api, "f8", mk(3, "f8(string)", 0, { STR }));
    def(L, api, "neg", mk(1, "neg(object)", 0, { OBJ }));
    def(L, api, "neg", mk(2, "neg(table with x)", 0, { TX }));
    def(L, api, "rec", mk(1, "rec(string)", 0, { STR }));
    def(L, api, "rec", mk(2, "rec(number) recursive", 4, { NUM }));
    def(L, api, "rec", mk(3, "rec(A const&)", 0, { CA }));
    def(L, api, "off", mk(1, "off(A const&)", 0, { CA }));                    // the winner depends on the dynamic offset
    def(L, api, "off", mk(2, "off(B const&)", 0, { CB }));
    def(L, api, "exp", mk(1, "exp(X&)", 0, { RX }));                          // expired entity: ambiguous instead of exp#1
    def(L, api, "exp", mk(2, "exp(A&)", 0, { RA }));
    lua_getfield(L, api, "rec"); t_recurseRef = luaL_ref(L, REG);
    // base class B and derived D: D's table falls back to B's (__index), so D's first def chains into B's head
    lua_createtable(L, 0, 2); const int bt = lbd::gettop(L);
    def(L, bt, "m", mk(1, "B.m(number)", 0, { NUM }));
    def(L, bt, "m", mk(2, "B.m(A const&)", 0, { CA }));
    lua_createtable(L, 0, 2); const int dt = lbd::gettop(L);
    lua_createtable(L, 0, 1); lua_pushvalue(L, bt); lua_setfield(L, -2, "__index"); lua_setmetatable(L, dt);
    def(L, dt, "m", mk(3, "D.m(string)", 0, { STR }));
    def(L, dt, "m", mk(4, "D.m(B&)", 0, { RB }));
    luaL_loadstring(L, kScript);
    lua_pushvalue(L, api); lua_pushvalue(L, dt); lua_pushvalue(L, bt); lua_pushnumber(L, calls); lua_pushnumber(L, seed);
    if (lua_pcall(L, 5, 1, 0) != 0) { rr.ok = false; rr.out = lua_tolstring(L, -1, nullptr); }
    else { rr.ok = true; rr.out = lua_tolstring(L, -1, nullptr); }
    rr.trace = trace; rr.scores = t_scores;
    AcquireSRWLockShared(&lbd::g_regLock);
    for (size_t i = before; lbd::g_chains && i < lbd::g_chains->size(); i++)
        if ((*lbd::g_chains)[i]->regTid == GetCurrentThreadId()) rr.chains.push_back((*lbd::g_chains)[i]);
    ReleaseSRWLockShared(&lbd::g_regLock);
    lua_close(L);                                                               // frees every function object (fo_gc)
    return rr;
}

static const int kSeeds[3] = { 12345, 777, 4242 };
static RunResult g_ref[3];
struct Job { int calls; int seeds[2]; int nSeeds; RunResult res[2]; };
static DWORD WINAPI job_thread(LPVOID p) {
    Job* j = (Job*)p;
    for (int i = 0; i < j->nSeeds; i++) j->res[i] = run(j->calls, kSeeds[j->seeds[i]]);
    return 0;
}
static volatile LONG g_reportStop;
static DWORD WINAPI report_thread(LPVOID) {      // the hook's snapshot thread: reports while states die
    while (!g_reportStop) {
        FILE* f = nullptr;
        if (!fopen_s(&f, "NUL", "w") && f) { lbd::summary(f); lbd::write_chains(f); lbd::write_timeline(f, 0.0, true); fclose(f); }
        Sleep(1);
    }
    return 0;
}
static int check(int mode, const RunResult& ref, const RunResult& r, int seedIdx) {
    int fails = 0;
    uint64_t calls_ = 0, mism = 0, mismNeg = 0, ver = 0, skip = 0, check_ = 0, miss = 0, slotBad = 0, keyFail = 0, foreign = 0, skipped = 0, stale = 0;
    for (lbd::Chain* c : r.chains) {
        calls_ += c->calls; ver += c->verified; skip += c->hitSkip - c->hitCheck; check_ += c->hitCheck; miss += c->miss; slotBad += c->slotBad;
        keyFail += c->keyFail; foreign += c->foreign; skipped += c->skipped; stale += c->stale;
        if (!strcmp(c->name, "neg")) mismNeg += c->mismatch; else mism += c->mismatch;
    }
    if (getenv("LBD_TEST_DUMP"))
        for (lbd::Chain* c : r.chains) {
            int keys = 0; if (c->cache) for (int j = 0; j < lbd::kSlots; j++) keys += c->cache[j].epoch != 0;
            printf("  %-6s n=%d calls=%llu win=%llu/%llu/%llu/%llu none=%llu keyfail=%llu keys=%d full=%llu mism=%llu skip=%llu skipped=%llu\n", c->name,
                   c->n, (unsigned long long)c->calls, (unsigned long long)c->win[0], (unsigned long long)c->win[1], (unsigned long long)c->win[2],
                   (unsigned long long)c->win[3], (unsigned long long)c->win[lbd::kMaxElems], (unsigned long long)c->keyFail, keys,
                   (unsigned long long)c->full, (unsigned long long)c->mismatch, (unsigned long long)c->hitSkip, (unsigned long long)c->skipped);
        }
    // mode 1 runs the non-exact "neg" chain too: its results may differ from the reference ONLY on "neg:" lines
    size_t diffs = 0, diffsNeg = 0, pos = 0, rpos = 0;
    while (pos < ref.out.size() || rpos < r.out.size()) {
        size_t e1 = ref.out.find('\n', pos), e2 = r.out.find('\n', rpos);
        std::string a = ref.out.substr(pos, e1 == std::string::npos ? std::string::npos : e1 - pos);
        std::string b = r.out.substr(rpos, e2 == std::string::npos ? std::string::npos : e2 - rpos);
        if (a != b) { if (a.rfind("neg:", 0) == 0) diffsNeg++; else { if (diffs < 5) printf("  DIFF mode %d seed %d:\n    ref %s\n    got %s\n", mode, kSeeds[seedIdx], a.c_str(), b.c_str()); diffs++; } }
        pos = e1 == std::string::npos ? ref.out.size() : e1 + 1; rpos = e2 == std::string::npos ? r.out.size() : e2 + 1;
    }
    const long long scoreDelta = (long long)ref.scores - (long long)r.scores;
    printf("mode %d seed %5d: %zu chains, %llu calls, key fail %llu, verified %llu, mismatches %llu (+ %llu planted), skips %llu "
           "(scorings saved %llu, reference - run = %lld), checks %llu, misses %llu, stale %llu, slot refusals %llu, foreign %llu; diffs %zu (+ %zu neg)\n",
           mode, kSeeds[seedIdx], r.chains.size(), (unsigned long long)calls_, (unsigned long long)keyFail, (unsigned long long)ver,
           (unsigned long long)mism, (unsigned long long)mismNeg, (unsigned long long)skip, (unsigned long long)skipped, scoreDelta,
           (unsigned long long)check_, (unsigned long long)miss, (unsigned long long)stale, (unsigned long long)slotBad, (unsigned long long)foreign,
           diffs, diffsNeg);
    if (!r.ok) { printf("  run failed: %s\n", r.out.c_str()); fails++; }
    if (diffs) fails++;
    if (mism) { printf("  mismatches on exact chains\n"); fails++; }
    if (!keyFail) { printf("  the unknown-holder case never reached\n"); fails++; }
    if (!stale && mode == 2) { printf("  epoch bumps never invalidated an entry\n"); fails++; }
    for (lbd::Chain* c : r.chains) if (!c->sig[0]) { printf("  a chain has no RTTI name (image range check?)\n"); fails++; break; }
    if (r.chains.size() != 23) { printf("  expected 23 chain registrations, got %zu\n", r.chains.size()); fails++; }
    if (mode == 2) {
        if (r.trace != ref.trace || diffsNeg) { printf("  verify mode changed behaviour\n"); fails++; }
        if (r.scores != ref.scores) { printf("  verify mode changed the scorings\n"); fails++; }
        if (!mismNeg) { printf("  verify mode did not detect the planted non-exact converter\n"); fails++; }
    } else {
        if (skip == 0) { printf("  active mode never skipped\n"); fails++; }
        if (scoreDelta != (long long)skipped) { printf("  scorings saved (%lld) != skipped overloads counted (%llu)\n", scoreDelta, (unsigned long long)skipped); fails++; }
        if (slotBad) { printf("  function slot check refused (Lua layout?)\n"); fails++; }
        if (!mismNeg) { printf("  the sampled check did not catch the planted non-exact converter\n"); fails++; }
    }
    return fails;
}

int main(int argc, char** argv) {
    if (argc < 2) { printf("usage: lbd_cache_test <lua-5.1.5.dll> [calls]\n"); return 2; }
    const int calls = argc > 2 ? atoi(argv[2]) : 200000;
    g_lua = LoadLibraryA(argv[1]);
    if (!g_lua) { printf("cannot load %s\n", argv[1]); return 2; }
#define G(n) n = (decltype(n))GetProcAddress(g_lua, #n); if (!n) { printf("missing %s\n", #n); return 2; }
    G(luaL_newstate) G(luaL_openlibs) G(luaL_loadstring) G(lua_pcall) G(lua_tolstring) G(lua_pushcclosure) G(lua_setfield) G(lua_getfield)
    G(lua_newuserdata) G(lua_setmetatable) G(lua_tonumber) G(lua_pushnumber) G(luaL_error) G(lua_error) G(lua_rawseti) G(lua_pushstring)
    G(lua_pushlightuserdata) G(lua_createtable) G(luaL_ref) G(lua_pushvalue) G(lua_settable) G(lua_rawget) G(lua_yield) G(lua_call)
    G(lua_close) G(lua_pushnil) G(lua_concat)
#undef G
    if (!lbd::resolve_lua(g_lua)) return 2;
    lbd::calibrate();
    if (!lbd::alloc_tables()) return 2;
    {   // the "engine image" whose RTTI names the chain table may print: this exe
        const uint8_t* base = (const uint8_t*)GetModuleHandleW(nullptr);
        const IMAGE_NT_HEADERS64* nt = (const IMAGE_NT_HEADERS64*)(base + ((const IMAGE_DOS_HEADER*)base)->e_lfanew);
        lbd::g_imageBase = (uint64_t)base; lbd::g_imageSize = nt->OptionalHeader.SizeOfImage;
    }
    lbd::g_getInstanceValue = (uint64_t)&get_instance_value;
    lbd::g_functionTag = (uint64_t)&g_functionTag;
    lbd::g_castInsertOrig = (lbd::cast_insert_t)&dummy_cast_insert;
    static volatile DWORD noServer = 0; lbd::g_srvTid = &noServer;
    { auto s = std::make_shared<X_ns::Xe>(); g_deadWeak = s; g_staleX = s.get(); }   // expired; the holder keeps the old pointer
    int fails = 0;
    {   // compute_key on an engine object it cannot read (a holder pointer into unmapped memory): no key, counted, stack kept
        lua_State* L = luaL_newstate();
        lua_createtable(L, 1, 0); lua_pushcclosure(L, get_instance_value, 0); lua_rawseti(L, -2, 1); const int mt = luaL_ref(L, REG);
        lua_pushnumber(L, 1);
        void** ud = (void**)lua_newuserdata(L, 0x30); memset(ud, 0, 0x30); ud[0] = (void*)0x10; ud[5] = &g_crepA;
        lbd::rawgeti(L, REG, mt); lua_setmetatable(L, -2);
        lua_pushstring(L, "x");
        const int top = lbd::gettop(L);
        lbd::Key k;
        const bool got = lbd::compute_key(L, k);
        printf("key fault: compute_key %s, lbd_key_faults %lld, stack %d -> %d\n", got ? "returned a key" : "no key", (long long)lbd::g_keyFault, top, lbd::gettop(L));
        if (got || lbd::g_keyFault != 1 || lbd::gettop(L) != top) { printf("  the guarded key read did not fall back cleanly\n"); fails++; }
        lua_close(L);
    }
    lbd::g_mode = 0;
    for (int i = 0; i < 3; i++) {
        g_ref[i] = run(calls, kSeeds[i]);
        printf("reference seed %5d: %s, %zu bytes of results, trace %zu bytes, %llu scorings\n", kSeeds[i], g_ref[i].ok ? "ok" : g_ref[i].out.c_str(),
               g_ref[i].out.size(), g_ref[i].trace.size(), (unsigned long long)g_ref[i].scores);
        if (!g_ref[i].ok) return 1;
    }
    for (int mode : { 2, 1 }) {
        lbd::g_mode = mode;
        // two Lua states on two threads at once (as the client and the server), the first thread then a third state
        // (function objects of the first freed by lua_close: addresses reused), and the snapshot reporter running throughout
        Job a{ calls, { 0, 2 }, 2, {} }, b{ calls, { 1, 0 }, 1, {} };
        g_reportStop = 0;
        HANDLE rep = CreateThread(nullptr, 0, report_thread, nullptr, 0, nullptr);
        HANDLE ta = CreateThread(nullptr, 0, job_thread, &a, 0, nullptr), tb = CreateThread(nullptr, 0, job_thread, &b, 0, nullptr);
        WaitForSingleObject(ta, INFINITE); WaitForSingleObject(tb, INFINITE);
        InterlockedExchange(&g_reportStop, 1); WaitForSingleObject(rep, INFINITE);
        CloseHandle(ta); CloseHandle(tb); CloseHandle(rep);
        fails += check(mode, g_ref[0], a.res[0], 0);
        fails += check(mode, g_ref[2], a.res[1], 2);
        fails += check(mode, g_ref[1], b.res[0], 1);
    }
    {   // lifecycle, one thread (nothing else registers): state 1 closes (its function objects freed), state 2 reuses their
        // addresses; a state-2 registration that makes no chain (a tail) at a dead head's address must clear that record
        lbd::g_mode = 1;
        RunResult r1 = run(calls, kSeeds[0]);
        const uint64_t cleared0 = lbd::g_regCleared;
        FO* spare = new FO();               // takes one freed address first: state 2's objects land one place off, so first
        RunResult r2 = run(calls, kSeeds[1]);   // registrations (tails, no chain) take addresses of state 1's chain heads
        delete spare;
        const uint64_t cleared = lbd::g_regCleared - cleared0;
        std::vector<uint64_t> objs1, heads1, objs2, tails2;
        for (lbd::Chain* c : r1.chains) { heads1.push_back(c->head); for (int i = 0; i < c->n; i++) objs1.push_back(c->elems[i]); }
        for (lbd::Chain* c : r2.chains) { tails2.push_back(c->elems[c->n - 1]); for (int i = 0; i < c->n; i++) objs2.push_back(c->elems[i]); }
        auto uniq = [](std::vector<uint64_t>& v) { std::sort(v.begin(), v.end()); v.erase(std::unique(v.begin(), v.end()), v.end()); };
        uniq(objs1); uniq(heads1); uniq(objs2); uniq(tails2);
        size_t reused = 0, tailOnDeadHead = 0;
        for (uint64_t p : objs2) reused += std::binary_search(objs1.begin(), objs1.end(), p);
        for (uint64_t p : tails2) tailOnDeadHead += std::binary_search(heads1.begin(), heads1.end(), p);
        printf("lifecycle: %ld function objects deleted by __gc so far; %zu of %zu function-object addresses of state 2 were state 1's; "
               "%zu tails on a dead head's address, %llu stale records cleared\n", g_foDeleted, reused, objs2.size(), tailOnDeadHead,
               (unsigned long long)cleared);
        fails += check(1, g_ref[0], r1, 0);
        fails += check(1, g_ref[1], r2, 1);
        if (!g_foDeleted) { printf("  no function object was freed at lua_close\n"); fails++; }
        if (!reused) { printf("  no address was reused: the lifecycle case was not exercised\n"); fails++; }
        if (cleared < tailOnDeadHead) { printf("  a stale record at a reused address was not cleared\n"); fails++; }
        if (!tailOnDeadHead) printf("  (no tail landed on a dead head's address in this run: the clear itself is not exercised)\n");
    }
    if (g_wrongEntry) { printf("entry points ran with a foreign function object %ld times\n", g_wrongEntry); fails++; }
    printf("%s\n", fails ? "FAIL" : "PASS");
    return fails ? 1 : 0;
}
