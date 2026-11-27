// lua_cb_core.h - the Lua-side parts of lua_noarg and pcall_reuse (server_phases.h), on the public Lua 5.1 C API plus two
// documented struct offsets. Shared with native\test\lua_cb_test.cpp, which runs them against the game's original
// lua-5.1.5.dll and our rebuild.
//
// lua_noarg: a Lua function with no fixed parameters that is not vararg never sees arguments: luaD_precall sets
//   top = base + numparams before its first instruction (extra arguments are dropped, the slots nil-filled). Calling it
//   without the argument is the same call; only the argument's own construction (allocations) disappears.
// pcall_reuse: luabind's pcall (engine 0x10D6240) pushes a NEW C closure of the error handler for every call. The handler
//   (0xC6A8E0) uses neither upvalues nor its environment, so one closure per Lua state, kept in the registry, behaves the
//   same. Only the number of Lua allocations changes (so GC steps / finalizers run at other moments).
#pragma once
#include <windows.h>
#include <stdint.h>
#include <limits.h>
#include <string.h>

struct lua_State;
typedef int (*lc_CFunction)(lua_State*);
static const int LC_REGISTRYINDEX = -10000, LC_TFUNCTION = 6;

struct LcApi {
    int (*gettop)(lua_State*); void (*settop)(lua_State*, int); int (*type)(lua_State*, int);
    const void* (*topointer)(lua_State*, int); void (*pushvalue)(lua_State*, int); void (*insert)(lua_State*, int);
    void (*remove)(lua_State*, int); void (*rawgeti)(lua_State*, int, int); void (*pushcclosure)(lua_State*, lc_CFunction, int);
    int (*pcall)(lua_State*, int, int, int); int (*ref)(lua_State*, int); lc_CFunction (*tocfunction)(lua_State*, int);
    int (*iscfunction)(lua_State*, int); int (*checkstack)(lua_State*, int);
    // grid-trace census (phase_diag only)
    const char* (*getupvalue)(lua_State*, int, int); void (*rawget)(lua_State*, int); void (*pushstring)(lua_State*, const char*);
    void (*unref)(lua_State*, int, int);
    bool load(HMODULE m) {
        if (!m) return false;
#define LC_GET(f, n) *(FARPROC*)&f = GetProcAddress(m, n); if (!f) return false;
        LC_GET(gettop, "lua_gettop") LC_GET(settop, "lua_settop") LC_GET(type, "lua_type") LC_GET(topointer, "lua_topointer")
        LC_GET(pushvalue, "lua_pushvalue") LC_GET(insert, "lua_insert") LC_GET(remove, "lua_remove") LC_GET(rawgeti, "lua_rawgeti")
        LC_GET(pushcclosure, "lua_pushcclosure") LC_GET(pcall, "lua_pcall") LC_GET(ref, "luaL_ref") LC_GET(tocfunction, "lua_tocfunction")
        LC_GET(iscfunction, "lua_iscfunction") LC_GET(checkstack, "lua_checkstack")
        LC_GET(getupvalue, "lua_getupvalue") LC_GET(rawget, "lua_rawget") LC_GET(pushstring, "lua_pushstring") LC_GET(unref, "luaL_unref")
#undef LC_GET
        return true;
    }
};

// Closure -> Proto at +0x20 (CommonHeader + isC/nupvalues + gclist + env; the same offset in the original dll and in our
// build, whose CommonHeader has one more byte). Proto: linedefined +96, lastlinedefined +100, numparams +113,
// is_vararg +114 (lobject.h). lc_proto_layout_ok compares two of them with lua_getinfo(">S") answers.
static const int kLcClosureProto = 0x20, kLcProtoLinedefined = 96, kLcProtoLastline = 100, kLcProtoNumparams = 113, kLcProtoVararg = 114;
static inline const uint8_t* lc_proto(const LcApi& A, lua_State* L, int idx) {
    if (A.type(L, idx) != LC_TFUNCTION || A.iscfunction(L, idx)) return nullptr;
    const uint8_t* cl = (const uint8_t*)A.topointer(L, idx);
    return cl ? *(const uint8_t* const*)(cl + kLcClosureProto) : nullptr;
}
static inline bool lc_proto_layout_ok(const uint8_t* p, int linedefined, int lastlinedefined) {
    return p && *(const int*)(p + kLcProtoLinedefined) == linedefined && *(const int*)(p + kLcProtoLastline) == lastlinedefined;
}
static inline int lc_noarg_eligible(const LcApi& A, lua_State* L, int idx) {
    const uint8_t* p = lc_proto(A, L, idx);
    return p && p[kLcProtoNumparams] == 0 && p[kLcProtoVararg] == 0;
}

// One error-handler closure per (registry, handler), referenced from the registry. A cached ref is used only if the
// registry slot still holds a C function with exactly this handler (a reloaded state can reuse the old registry's address).
struct LcHandlerCache { const void* reg[4] = {}; lc_CFunction fn[4] = {}; int ref[4] = {}; int n = 0, next = 0; };
struct LcPcallStats { uint64_t calls = 0, hits = 0, creates = 0, stale = 0, fallback = 0; };
// Same stack effect and result as the engine's pcall wrapper. Returns INT_MIN when the caller must run the engine's
// own code instead (no function slot below the arguments, or no stack room for the first creation).
static inline int lc_pcall_reuse(const LcApi& A, LcHandlerCache& c, LcPcallStats& st, lc_CFunction handler, lua_State* L, int nargs, int nres) {
    st.calls++;
    if (!handler) return A.pcall(L, nargs, nres, 0);       // the engine: no handler -> errfunc 0, nothing inserted
    const int base = A.gettop(L) - nargs;
    if (base <= 0) { st.fallback++; return INT_MIN; }
    const void* reg = A.topointer(L, LC_REGISTRYINDEX);
    bool pushed = false;
    for (int i = 0; i < c.n; i++) {
        if (c.reg[i] != reg || c.fn[i] != handler) continue;
        A.rawgeti(L, LC_REGISTRYINDEX, c.ref[i]);
        if (A.tocfunction(L, -1) == handler) { pushed = true; st.hits++; }
        else { A.settop(L, -2); st.stale++; c.reg[i] = nullptr; c.fn[i] = nullptr; }
        break;
    }
    if (!pushed) {
        if (!A.checkstack(L, 2)) { st.fallback++; return INT_MIN; }
        A.pushcclosure(L, handler, 0);
        A.pushvalue(L, -1);
        const int ref = A.ref(L, LC_REGISTRYINDEX);       // pops the copy
        int slot = -1;
        for (int i = 0; i < c.n; i++) if (!c.reg[i]) { slot = i; break; }
        if (slot < 0) { if (c.n < 4) slot = c.n++; else { slot = c.next; c.next = (c.next + 1) & 3; } }
        c.reg[slot] = reg; c.fn[slot] = handler; c.ref[slot] = ref;
        st.creates++;
    }
    A.insert(L, base);
    const int r = A.pcall(L, nargs, nres, base);
    A.remove(L, base);
    return r;
}

// ---- grid-trace census (phase_diag only). radiant.entities.trace_grid_location (radiant/modules/entities.lua:1315)
// returns a FilteredTrace whose engine callback is ONE shared wrapper (filtered_trace.lua:7 "function(...)", or the
// stonehearth_expanded_tracefix grid_trace wrapper), so a census by function lumps every subscriber into one row. lc_grid_probe resolves
// the real subscriber (wrapper upvalue `self` -> rawget `_changed_cb`) and pins the closure that holds the
// `last_location` upvalue (stock: the wrapper's `filter_fn` upvalue; grid_trace: the wrapper itself); lc_grid_after
// tells whether that upvalue was replaced during the call. It is replaced only when the entity's grid location changed
// (a new Point3 is allocated while the old one is still referenced, so the identity always differs). Public API only;
// needs upvalue names (debug info), otherwise the probe declines and the call stays in the wrapper's row.
struct LcGridProbe { const void* sub = nullptr; const uint8_t* subProto = nullptr; int holderRef = -2, lastUp = 0; const void* lastBefore = nullptr; };
static inline int lc_upvalue_index(const LcApi& A, lua_State* L, int fnIdx, const char* want) {
    for (int n = 1; n <= 64; n++) {
        const char* name = A.getupvalue(L, fnIdx, n);      // pushes the value when it returns a name
        if (!name) return 0;
        A.settop(L, -2);
        if (strcmp(name, want) == 0) return n;
    }
    return 0;
}
// Pushes the subscriber callback of the wrapper at absolute index fnIdx (or nothing); returns whether it pushed one.
static inline bool lc_grid_push_sub(const LcApi& A, lua_State* L, int fnIdx) {
    const int top = A.gettop(L);
    const int us = lc_upvalue_index(A, L, fnIdx, "self");
    if (!us) return false;
    A.getupvalue(L, fnIdx, us);
    if (A.type(L, -1) == 5) {                             // LUA_TTABLE
        A.pushstring(L, "_changed_cb"); A.rawget(L, -2);
        if (A.type(L, -1) == LC_TFUNCTION) { A.remove(L, -2); return true; }
    }
    A.settop(L, top);
    return false;
}
// fnIdx: absolute index of the function about to be called. Stack unchanged on return. True = a grid wrapper (pinned).
static inline bool lc_grid_probe(const LcApi& A, lua_State* L, int fnIdx, LcGridProbe& g) {
    g = LcGridProbe();
    if (fnIdx < 1 || A.type(L, fnIdx) != LC_TFUNCTION || A.iscfunction(L, fnIdx) || !A.checkstack(L, 6)) return false;
    const int top = A.gettop(L);
    if (!lc_upvalue_index(A, L, fnIdx, "self")) return false;
    int holder = 0, ul = lc_upvalue_index(A, L, fnIdx, "last_location");
    if (ul) { A.pushvalue(L, fnIdx); holder = A.gettop(L); }
    else {
        const int uf = lc_upvalue_index(A, L, fnIdx, "filter_fn");
        if (uf) {
            A.getupvalue(L, fnIdx, uf);
            if (A.type(L, -1) == LC_TFUNCTION && !A.iscfunction(L, -1)) { holder = A.gettop(L); ul = lc_upvalue_index(A, L, holder, "last_location"); }
        }
    }
    if (!holder || !ul) { A.settop(L, top); return false; }
    if (lc_grid_push_sub(A, L, fnIdx)) { g.sub = A.topointer(L, -1); g.subProto = lc_proto(A, L, -1); A.settop(L, -2); }
    g.lastUp = ul;
    A.getupvalue(L, holder, ul); g.lastBefore = A.topointer(L, -1); A.settop(L, -2);
    g.holderRef = A.ref(L, LC_REGISTRYINDEX);             // pops the holder (on top)
    A.settop(L, top);
    return true;
}
// After the call: 1 = last_location was replaced (grid location changed), 0 = not, -1 = unknown. Releases the pin.
static inline int lc_grid_after(const LcApi& A, lua_State* L, const LcGridProbe& g) {
    if (g.holderRef < 0) return -1;
    int r = -1;
    if (A.checkstack(L, 2)) {
        const int top = A.gettop(L);
        A.rawgeti(L, LC_REGISTRYINDEX, g.holderRef);
        if (A.getupvalue(L, -1, g.lastUp)) r = A.topointer(L, -1) != g.lastBefore ? 1 : 0;
        A.settop(L, top);
    }
    A.unref(L, LC_REGISTRYINDEX, g.holderRef);
    return r;
}