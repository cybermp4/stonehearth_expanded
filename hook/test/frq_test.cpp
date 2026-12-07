// frq_test.cpp - offline test of the hook's filter_req_comp (hook\src\filter_req.h, stonehearth_expanded_ace PATCH 76).
// A real Lua state (the given lua-5.1.5.dll) holds the listing exactly as PATCH 76 builds it (stonehearth_expanded_ace.
// _req_component, [0] = marker, function -> component name / false); invoker objects are {lua_State*, registry ref} as in
// the engine's luabind object; entities are weak_ptr {ptr, ctrl} with MSVC-layout control blocks; the two engine lookups
// are mocks over per-entity component sets (native / Lua) that hand out shared_ptrs with their own control blocks.
// 200,000 random calls (6 functions: 2 listed for the component, 1 marked false, 1 listed for another component, 2 not
// listed; entities alive / expired / empty, with the component as a native one, a Lua one, none or another one), with
// listing edits, function swaps behind the same invoker object (a new ref), and two Lua state restarts (the old state
// closed, a new one at whatever address; the invoker objects kept) in the middle. Checked per call: frq_try answers 1
// exactly when the object's current function is listed for the component and the entity is alive without it; reference
// counts of entities and handed-out components come back to where they were; no Lua stack left behind.
// Usage: frq_test.exe <lua-5.1.5.dll> [calls]
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <intrin.h>
#include <cstdio>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <cstdarg>
#include <string>
#include <set>
#include <vector>
#include <unordered_map>
#include <algorithm>

struct lua_State;
static int g_logs;
static void logf(const char* fmt, ...) { if (g_logs++ < 20) { va_list a; va_start(a, fmt); vprintf(fmt, a); va_end(a); printf("\n"); } }
#include "filter_req.h"   // hook\src (build_frq_test.cmd: /I)

typedef lua_State* (*newstate_t)();
typedef void (*openlibs_t)(lua_State*);
typedef int (*loadstring_t)(lua_State*, const char*);
typedef int (*pcall_t)(lua_State*, int, int, int);
typedef void (*close_t)(lua_State*);
typedef void (*getfield_t)(lua_State*, int, const char*);
static newstate_t p_newstate; static openlibs_t p_openlibs; static loadstring_t p_loadstring; static pcall_t p_pcall;
static close_t p_close; static getfield_t p_getfield;

static int g_fail;
static void check(bool c, const char* what, long long n = -1) { if (!c && g_fail++ < 30) printf("FAIL: %s (%lld)\n", what, n); }

// --- control blocks and entities -------------------------------------------------------------------------------------
struct Ctrl { void** vt; volatile long uses; volatile long weaks; int destroyed; int deleted; };
static void ctrl_destroy(Ctrl* c) { c->destroyed++; }
static void ctrl_delete(Ctrl* c) { c->deleted++; }
static void* g_ctrlVt[2] = { (void*)ctrl_destroy, (void*)ctrl_delete };
struct Ent { std::set<std::string> native, lua; Ctrl ctrl; };
static Ctrl g_compCtrl;                                     // the control block of every component handed out
static long g_handedOut;                                    // components handed out and not yet released (by uses count)
static uint64_t* mock_lookup(Ent* e, uint64_t* out, const char* name, bool lua) {
    const std::set<std::string>& s = lua ? e->lua : e->native;
    if (s.count(name)) { _InterlockedIncrement(&g_compCtrl.uses); out[0] = (uint64_t)&g_compCtrl + 64; out[1] = (uint64_t)&g_compCtrl; }
    else { out[0] = 0; out[1] = 0; }
    return out;
}
static uint64_t* mock_native(void* e, uint64_t* out, const char* name, uint64_t) { return mock_lookup((Ent*)e, out, name, false); }
static uint64_t* mock_lua(void* e, uint64_t* out, const char* name, uint64_t) { return mock_lookup((Ent*)e, out, name, true); }

// --- Lua side --------------------------------------------------------------------------------------------------------
static const char* kSetup =
    "stonehearth_expanded_ace = { _req_component = { [0] = 'stonehearth_expanded_req_component' } }\n"
    "local list = stonehearth_expanded_ace._req_component\n"
    "F = {}\n"
    "for i = 1, 6 do F[i] = function(item) return false end end\n"
    "list[F[1]] = 'stonehearth_ace:periodic_interaction'\n"
    "list[F[2]] = 'stonehearth_ace:periodic_interaction'\n"
    "list[F[3]] = false\n"
    "list[F[4]] = 'other_mod:component'\n"
    "-- a decoy: a marked-looking table that is not the listing, and junk in the registry around the refs\n"
    "DECOY = { [0] = 'not the marker' }\n"
    "DECOY[F[5]] = 'stonehearth_ace:periodic_interaction'\n";
static const char* kComp = "stonehearth_ace:periodic_interaction";
static int run(lua_State* L, const char* code) {
    if (p_loadstring(L, code) || p_pcall(L, 0, 0, 0)) { printf("lua error: %s\n", g_frqLua.tolstring(L, -1, nullptr)); g_frqLua.settop(L, 0); return 0; }
    return 1;
}
static int ref_of(lua_State* L, const char* expr) {          // a registry ref to the value of a Lua expression
    std::string c = "__tmp = " + std::string(expr);
    if (!run(L, c.c_str())) return -2;
    p_getfield(L, FRQ_GLOBALS, "__tmp");
    return g_frqLua.ref(L, FRQ_REG);
}
// What the listing says now, from Lua itself (the reference answer): the component the function is listed for, or ""
static std::string listed_in_lua(lua_State* L, int ref) {
    g_frqLua.rawgeti(L, FRQ_REG, ref);
    p_getfield(L, FRQ_GLOBALS, "stonehearth_expanded_ace");
    std::string r;
    if (g_frqLua.type(L, -1) == FRQ_TTABLE) {
        p_getfield(L, -1, "_req_component");
        if (g_frqLua.type(L, -1) == FRQ_TTABLE) {
            g_frqLua.pushvalue(L, -3);
            g_frqLua.rawget(L, -2);
            if (g_frqLua.type(L, -1) == FRQ_TSTRING) r = g_frqLua.tolstring(L, -1, nullptr);
            g_frqLua.settop(L, -2);
        }
        g_frqLua.settop(L, -2);
    }
    g_frqLua.settop(L, -3);
    return r;
}

struct Obj { lua_State* L; int ref; int pad; };              // the engine's luabind object: L +0, ref +8
static_assert(sizeof(Obj) == 16, "layout");

int main(int argc, char** argv) {
    if (argc < 2) { printf("usage: frq_test.exe <lua-5.1.5.dll> [calls]\n"); return 2; }
    const long long calls = argc > 2 ? atoll(argv[2]) : 200000;
    HMODULE h = LoadLibraryA(argv[1]);
    if (!h) { printf("cannot load %s\n", argv[1]); return 2; }
    p_newstate = (newstate_t)GetProcAddress(h, "luaL_newstate"); p_openlibs = (openlibs_t)GetProcAddress(h, "luaL_openlibs");
    p_loadstring = (loadstring_t)GetProcAddress(h, "luaL_loadstring"); p_pcall = (pcall_t)GetProcAddress(h, "lua_pcall");
    p_close = (close_t)GetProcAddress(h, "lua_close"); p_getfield = (getfield_t)GetProcAddress(h, "lua_getfield");
    if (!p_newstate || !p_openlibs || !p_loadstring || !p_pcall || !p_close || !p_getfield || !frq_set_lua_api(h)) { printf("Lua API missing\n"); return 2; }
    g_frqNativeComp = mock_native; g_frqLuaComp = mock_lua;
    g_frqHints = new std::unordered_map<uint64_t, FrqHint>();
    g_compCtrl.vt = g_ctrlVt; g_compCtrl.uses = 1000000; g_compCtrl.weaks = 1;

    // entities: 0 none, 1 native comp, 2 Lua comp, 3 another comp only, 4 both; each alive / expired / empty
    std::vector<Ent*> ents;
    for (int i = 0; i < 60; i++) {
        Ent* e = new Ent();
        e->ctrl.vt = g_ctrlVt; e->ctrl.uses = 1 + i % 3; e->ctrl.weaks = 3;
        switch (i % 5) {
            case 1: e->native.insert(kComp); break;
            case 2: e->lua.insert(kComp); break;
            case 3: e->lua.insert("other_mod:component"); break;
            case 4: e->native.insert(kComp); e->lua.insert(kComp); break;
        }
        ents.push_back(e);
    }
    struct Arg { uint64_t p, c; Ent* e; int kind; };           // kind 0 alive, 1 expired, 2 empty
    std::vector<Arg> args;
    for (Ent* e : ents) args.push_back({ (uint64_t)e, (uint64_t)&e->ctrl, e, 0 });
    for (int i = 0; i < 10; i++) { Ent* e = new Ent(); e->ctrl.vt = g_ctrlVt; e->ctrl.uses = 0; e->ctrl.weaks = 1; args.push_back({ (uint64_t)e, (uint64_t)&e->ctrl, e, 1 }); }
    args.push_back({ 0, 0, nullptr, 2 });

    lua_State* L = nullptr;
    std::vector<Obj*> objs;
    auto start_state = [&](int gen) {
        if (L) p_close(L);
        L = p_newstate(); p_openlibs(L);
        // some junk refs first, so ref numbers differ between generations (gen 1 reuses gen 0's numbers on purpose)
        for (int j = 0; j < gen * 3; j++) ref_of(L, "{}");
        if (gen == 2) ref_of(L, "{ [0] = 'stonehearth_expanded_req_component' }");   // a marked table that lists nothing, at an old ref
        run(L, kSetup);
        for (int i = 0; i < 6; i++) {
            char e[32]; sprintf_s(e, "F[%d]", i + 1);
            if ((int)objs.size() <= i) { objs.push_back(new Obj()); }
            objs[i]->L = L; objs[i]->ref = ref_of(L, e);          // the SAME invoker objects, new state and refs
        }
    };
    start_state(0);
    uint32_t seed = 12345;
    auto rnd = [&](uint32_t n) { seed = seed * 1103515245u + 12345u; return (seed >> 8) % n; };
    long long answered = 0, ranLua = 0, mismatches = 0, missed = 0;
    for (long long n = 0; n < calls; n++) {
        if (n == calls / 3) start_state(1);
        if (n == 2 * calls / 3) start_state(2);
        const uint32_t ev = rnd(1000);
        if (ev == 0) run(L, "stonehearth_expanded_ace._req_component[F[1]] = nil");
        else if (ev == 1) run(L, "stonehearth_expanded_ace._req_component[F[1]] = 'stonehearth_ace:periodic_interaction'");
        else if (ev == 2) run(L, "stonehearth_expanded_ace._req_component[F[6]] = 'stonehearth_ace:periodic_interaction'");
        else if (ev == 3) run(L, "stonehearth_expanded_ace._req_component[F[6]] = nil");
        else if (ev == 4) { Obj* o = objs[rnd(6)]; o->ref = ref_of(L, rnd(2) ? "F[2]" : "F[5]"); }   // same object, another function
        else if (ev == 5) { Obj* o = objs[rnd(6)]; o->ref = ref_of(L, "function() return false end"); }
        Obj* o = objs[rnd(6)];
        Arg& a = args[rnd((uint32_t)args.size())];
        const int top0 = g_frqLua.gettop(L);
        const long uses0 = a.e ? a.e->ctrl.uses : 0;
        const long comp0 = g_compCtrl.uses;
        uint64_t wp[2] = { a.p, a.c };
        const int got = frq_try((uint64_t)o, (uint64_t)wp);
        const std::string comp = listed_in_lua(L, o->ref);
        const bool listed = !comp.empty();
        const bool has = a.e && (a.e->native.count(comp) || a.e->lua.count(comp));
        const int want = listed && a.kind == 0 && !has ? 1 : 0;
        // an answer here that Lua's listing does not back is wrong (unsafe); a missed one only costs time: a negative hint
        // made while a function was unlisted, or the first call after a state restart / listing change
        if (got == 1 && want == 0) {
            mismatches++;
            if (mismatches <= 5) printf("  unsafe at %lld: object %d, listed %d, entity kind %d, has %d\n", n, (int)(std::find(objs.begin(), objs.end(), o) - objs.begin()), (int)listed, a.kind, (int)has);
            check(false, "answered here although not listed / entity alive with the component", n);
        }
        if (got == 0 && want == 1) missed++;
        check(g_frqLua.gettop(L) == top0, "Lua stack left as it was", n);
        check(!a.e || a.e->ctrl.uses == uses0, "entity reference count back", n);
        check(g_compCtrl.uses == comp0, "handed-out component references released", n);
        check(!a.e || (a.e->ctrl.destroyed == 0 && a.e->ctrl.deleted == 0), "no entity destroyed by the test's own lock / unlock", n);
        if (got) answered++; else ranLua++;
    }
    check(answered > calls / 20, "a fair share answered here", answered);
    check(missed < answered / 2, "missed answers stay a minority (negative hints are looked at again every 4,096 calls)", missed);
    check(g_frqErrors == 0, "no errors", (long long)g_frqErrors);
    // a stale listing reference that now holds an UNMARKED table mapping the function to the component (as a reused
    // registry slot could after a state restart): the marker check must refuse it
    {
        Ent* free_e = nullptr;
        for (Ent* e : ents) if (e->ctrl.uses > 0 && e->native.empty() && e->lua.empty()) { free_e = e; break; }
        uint64_t wpf[2] = { (uint64_t)free_e, (uint64_t)&free_e->ctrl };
        run(L, "stonehearth_expanded_ace._req_component[F[1]] = 'stonehearth_ace:periodic_interaction'\n"
               "DECOY2 = {}; DECOY2[F[1]] = 'stonehearth_ace:periodic_interaction'");
        objs[0]->ref = ref_of(L, "F[1]");
        check(frq_try((uint64_t)objs[0], (uint64_t)wpf) == 1, "listed function, entity without the component: answered here");
        run(L, "stonehearth_expanded_ace._req_component[F[1]] = nil");
        const int real = g_frqTref;
        g_frqTref = ref_of(L, "DECOY2");
        check(frq_try((uint64_t)objs[0], (uint64_t)wpf) == 0, "stale reference to an unmarked table that maps the function: not answered");
        g_frqTref = real;
        check(frq_try((uint64_t)objs[0], (uint64_t)wpf) == 0, "unlisted function: not answered");
    }
    // an invoker object with no state: Lua decides
    Obj none = { nullptr, 5, 0 };
    uint64_t wp0[2] = { args[0].p, args[0].c };
    check(frq_try((uint64_t)&none, (uint64_t)wp0) == 0, "object without a state: no answer");
    p_close(L);
    printf("frq_test: %s (%d failures; %lld calls: %lld answered here, %lld to Lua, %lld missed, %lld unsafe; %llu resolves, %llu unlisted, %llu expired/empty, %llu with the component)\n",
           g_fail == 0 && mismatches == 0 ? "PASS" : "FAIL", g_fail, calls, answered, ranLua, missed, mismatches, (unsigned long long)g_frqResolves,
           (unsigned long long)g_frqUnlisted, (unsigned long long)g_frqNoEntity, (unsigned long long)g_frqHasComp);
    return g_fail == 0 && mismatches == 0 ? 0 : 1;
}
