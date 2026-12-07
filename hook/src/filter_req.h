// filter_req.h - filter_req_comp (exact; default on; 2026-11-22, shared note filter_cache_cb_plan.md section 12, PATCH 76
// of stonehearth_expanded_ace). Included by filter_probe.h, whose spatial cache filter invoker hook (0xE90A90) calls it.
//
// stonehearth_expanded_ace lists Lua filter functions in stonehearth_expanded_ace._req_component (function -> the name of
// a Lua component). A listed filter returns false for every entity that has no component of that name. The one listed
// today is ACE's per-hearthling "periodic interaction (current user)" filter (periodic_interaction_current_action.lua:
// 38-40, via _interact_filter_fn 8-16): one spatial cache per hearthling, each running it on every entity at creation and
// on every reconsider (fprobe_405_4x: 7.55 M calls, 51 % of all Lua filter time).
// Here, a call of a listed filter through the invoker is answered with false, without the Lua call, when the entity is
// alive and has no component of that name. The test is the one Entity:get_component makes (om::Entity::get_component
// 0x633A10): the native component of that name (GetComponentLocked 0x62AD50), then the Lua component map (0x62C2B0).
// Both empty = get_component returns nil = the filter's "not periodic_interaction -> return false". An entity with the
// component, an expired or empty entity reference, or anything unexpected runs the Lua filter as before. Same calls,
// same answers.
// Per call, before answering, the function that cache calls is checked to be listed for that component in the live
// listing (a registry reference to it, checked by its marker [0] = "stonehearth_expanded_req_component"), so no answer
// can outlive a save load or a changed listing. filter_req_comp=2 (verify) runs the Lua filter on every call it would
// answer, returns Lua's answer and counts disagreements. Offline test: hook\test\build_frq_test.cmd (frq_test.cpp).
#pragma once

typedef uint64_t* (*frq_lookup_t)(void* ent, uint64_t* out, const char* name, uint64_t unused);
static const uint32_t kRvaFrqNativeComp = 0x62AD50;   // om::Entity::GetComponentLocked(entity, out shared_ptr, const char*)
static const uint32_t kRvaFrqLuaComp    = 0x62C2B0;   // the entity's Lua component (DataStore) of that name, or empty
static const uint8_t kFrqNativeCompBytes[16] = {0x4C,0x89,0x44,0x24,0x18,0x48,0x89,0x54,0x24,0x10,0x48,0x89,0x4C,0x24,0x08,0x55};
static const uint8_t kFrqLuaCompBytes[16]    = {0x48,0x89,0x5C,0x24,0x10,0x48,0x89,0x74,0x24,0x18,0x57,0x48,0x81,0xEC,0x80,0x00};
static const char kFrqMarker[] = "stonehearth_expanded_req_component";   // listing[0] (set by PATCH 76)

typedef int (*frq_gettop_t)(lua_State*);
typedef void (*frq_settop_t)(lua_State*, int);
typedef int (*frq_checkstack_t)(lua_State*, int);
typedef void (*frq_pushstring_t)(lua_State*, const char*);
typedef void (*frq_rawget_t)(lua_State*, int);
typedef void (*frq_rawgeti_t)(lua_State*, int, int);
typedef int (*frq_type_t)(lua_State*, int);
typedef const char* (*frq_tolstring_t)(lua_State*, int, size_t*);
typedef int (*frq_rawequal_t)(lua_State*, int, int);
typedef void (*frq_pushvalue_t)(lua_State*, int);
typedef int (*frq_ref_t)(lua_State*, int);
static struct FrqLua {
    frq_gettop_t gettop; frq_settop_t settop; frq_checkstack_t checkstack; frq_pushstring_t pushstring; frq_rawget_t rawget;
    frq_rawgeti_t rawgeti; frq_type_t type; frq_tolstring_t tolstring; frq_rawequal_t rawequal; frq_pushvalue_t pushvalue; frq_ref_t ref;
} g_frqLua;
enum { FRQ_REG = -10000, FRQ_GLOBALS = -10002, FRQ_TSTRING = 4, FRQ_TTABLE = 5, FRQ_TFUNCTION = 6 };

static int g_frqMode;                                       // 0 off, 1 on, 2 verify
static frq_lookup_t g_frqNativeComp, g_frqLuaComp;
static const int kFrqMaxNames = 8;
static char g_frqNames[kFrqMaxNames][96];
static int g_frqNameCount;
struct FrqHint { uint64_t L; int ref; int name; uint32_t negCalls; };   // name: -1 = not listed, else an index into g_frqNames
static std::unordered_map<uint64_t, FrqHint>* g_frqHints;   // invoker object (luabind object in the cache) -> hint
static int g_frqTref = -2;                                  // registry ref to the listing (LUA_NOREF until made)
static uint64_t g_frqTrefL;                                 // ... in this Lua state
static uint64_t g_frqAnswered, g_frqHasComp, g_frqListedSeen, g_frqResolves, g_frqUnlisted, g_frqVerifyN, g_frqVerifyBad,
                g_frqNoEntity, g_frqErrors;
static int64_t g_frqLastLogMs = -1;

static bool frq_set_lua_api(HMODULE lua) {
    if (!lua) return false;
#define FRQ_GET(f, n) g_frqLua.f = (decltype(g_frqLua.f))GetProcAddress(lua, n); if (!g_frqLua.f) return false;
    FRQ_GET(gettop, "lua_gettop") FRQ_GET(settop, "lua_settop") FRQ_GET(checkstack, "lua_checkstack")
    FRQ_GET(pushstring, "lua_pushstring") FRQ_GET(rawget, "lua_rawget") FRQ_GET(rawgeti, "lua_rawgeti") FRQ_GET(type, "lua_type")
    FRQ_GET(tolstring, "lua_tolstring") FRQ_GET(rawequal, "lua_rawequal") FRQ_GET(pushvalue, "lua_pushvalue") FRQ_GET(ref, "luaL_ref")
#undef FRQ_GET
    return true;
}

// Resolve one invoker object: is its function listed? Fills h (name -1 = not listed). 1 = ok, 0 = could not tell.
// The Lua stack is left as it was. Raw gets only (no metamethods, no Lua code runs).
static int frq_resolve_seh(uint64_t a, FrqHint* h) {
    __try {
        lua_State* L = *(lua_State**)a;
        const int ref = *(const int*)(a + 8);
        h->L = (uint64_t)L; h->ref = ref; h->name = -1;
        if (!L) return 1;
        if (!g_frqLua.checkstack(L, 6)) return 0;
        const int top = g_frqLua.gettop(L);
        g_frqLua.pushstring(L, "stonehearth_expanded_ace");
        g_frqLua.rawget(L, FRQ_GLOBALS);                                  // top+1: the mod table
        if (g_frqLua.type(L, -1) == FRQ_TTABLE) {
            g_frqLua.pushstring(L, "_req_component");
            g_frqLua.rawget(L, -2);                                       // top+2: the listing
            if (g_frqLua.type(L, -1) == FRQ_TTABLE) {
                g_frqLua.rawgeti(L, -1, 0);                               // top+3: its marker
                const bool marked = g_frqLua.type(L, -1) == FRQ_TSTRING && !strcmp(g_frqLua.tolstring(L, -1, nullptr), kFrqMarker);
                g_frqLua.settop(L, top + 2);
                if (marked) {
                    g_frqLua.rawgeti(L, FRQ_REG, ref);                    // top+3: the filter function
                    if (g_frqLua.type(L, -1) == FRQ_TFUNCTION) {
                        g_frqLua.rawget(L, top + 2);                      // top+3: listing[fn]
                        if (g_frqLua.type(L, -1) == FRQ_TSTRING) {
                            size_t n = 0;
                            const char* s = g_frqLua.tolstring(L, -1, &n);
                            int k = 0;
                            while (k < g_frqNameCount && strcmp(g_frqNames[k], s)) k++;
                            if (k == g_frqNameCount && k < kFrqMaxNames && n + 1 < sizeof(g_frqNames[0]) && strlen(s) == n) {
                                memcpy(g_frqNames[k], s, n + 1);
                                g_frqNameCount++;
                            }
                            if (k < g_frqNameCount) {
                                h->name = k;
                                // one registry reference to the listing per Lua state, for the per-call check
                                bool same = false;
                                if (g_frqTrefL == (uint64_t)L && g_frqTref > 0) {
                                    g_frqLua.rawgeti(L, FRQ_REG, g_frqTref);
                                    same = g_frqLua.rawequal(L, -1, top + 2) != 0;
                                    g_frqLua.settop(L, -2);
                                }
                                if (!same) {
                                    g_frqLua.pushvalue(L, top + 2);
                                    g_frqTref = g_frqLua.ref(L, FRQ_REG);
                                    g_frqTrefL = (uint64_t)L;
                                }
                            }
                        }
                    }
                }
            }
        }
        g_frqLua.settop(L, top);
        return 1;
    } __except (EXCEPTION_EXECUTE_HANDLER) { return 0; }
}

// Per call: is the invoker object's current function listed for g_frqNames[name] in the listing behind g_frqTref (a
// marked table)? 1 yes, 0 no, -1 error. A stale reference (a new Lua state at the same address) finds no marked table
// listing this function, unless it is the new state's own listing: then the answer is right for the new state too.
static int frq_listed_seh(uint64_t a, int name) {
    __try {
        lua_State* L = *(lua_State**)a;
        const int ref = *(const int*)(a + 8);
        if (!L || (uint64_t)L != g_frqTrefL || g_frqTref <= 0) return 0;
        if (!g_frqLua.checkstack(L, 3)) return 0;
        const int top = g_frqLua.gettop(L);
        int ok = 0;
        g_frqLua.rawgeti(L, FRQ_REG, g_frqTref);                          // top+1: the listing (if still that)
        if (g_frqLua.type(L, -1) == FRQ_TTABLE) {
            g_frqLua.rawgeti(L, -1, 0);                                   // top+2: marker
            const bool marked = g_frqLua.type(L, -1) == FRQ_TSTRING && !strcmp(g_frqLua.tolstring(L, -1, nullptr), kFrqMarker);
            g_frqLua.settop(L, top + 1);
            if (marked) {
                g_frqLua.rawgeti(L, FRQ_REG, ref);                        // top+2: the function the cache calls now
                g_frqLua.rawget(L, top + 1);                              // top+2: listing[fn]
                if (g_frqLua.type(L, -1) == FRQ_TSTRING) ok = !strcmp(g_frqLua.tolstring(L, -1, nullptr), g_frqNames[name]);
            }
        }
        g_frqLua.settop(L, top);
        return ok;
    } __except (EXCEPTION_EXECUTE_HANDLER) { return -1; }
}

// std::shared_ptr control block (MSVC _Ref_count_base): uses +8, weaks +0xC, vtable [0] _Destroy, [1] _Delete_this
static void frq_release(uint64_t ctrl) {
    if (!ctrl) return;
    if (_InterlockedDecrement((volatile long*)(ctrl + 8)) == 0) {
        (*(void (**)(uint64_t))(*(uint64_t*)ctrl))(ctrl);
        if (_InterlockedDecrement((volatile long*)(ctrl + 12)) == 0) (*(void (**)(uint64_t))(*(uint64_t*)ctrl + 8))(ctrl);
    }
}
// The invoker's entity argument is a std::weak_ptr<om::Entity> {ptr, ctrl}. 0 = alive and no component of that name,
// 1 = it has one, 2 = expired or empty (the Lua filter decides), -1 = error.
static int frq_has_comp_seh(uint64_t wp, const char* name) {
    __try {
        const uint64_t ent = ((const uint64_t*)wp)[0], ctrl = ((const uint64_t*)wp)[1];
        if (!ent || !ctrl) return 2;
        volatile long* uses = (volatile long*)(ctrl + 8);
        long u = *uses;
        for (;;) {                                                        // weak_ptr::lock
            if (u == 0) return 2;
            const long p = _InterlockedCompareExchange(uses, u + 1, u);
            if (p == u) break;
            u = p;
        }
        uint64_t out[2] = { 0, 0 };
        g_frqNativeComp((void*)ent, out, name, 0);
        int has = out[0] != 0;
        frq_release(out[1]);
        if (!has) {
            out[0] = out[1] = 0;
            g_frqLuaComp((void*)ent, out, name, 0);
            has = out[0] != 0;
            frq_release(out[1]);
        }
        frq_release(ctrl);
        return has;
    } __except (EXCEPTION_EXECUTE_HANDLER) { return -1; }
}

// Install-time checks: the Lua API, and the two engine lookups by their first 16 bytes (stonehearthd.dll 1.1.0.949).
static bool frq_init(HMODULE lua, uintptr_t engBase) {
    if (!frq_set_lua_api(lua)) { logf("filter_req_comp: Lua API functions not found -> OFF"); return false; }
    const uint8_t* nc = (const uint8_t*)(engBase + kRvaFrqNativeComp);
    const uint8_t* lc = (const uint8_t*)(engBase + kRvaFrqLuaComp);
    if (memcmp(nc, kFrqNativeCompBytes, 16) || memcmp(lc, kFrqLuaCompBytes, 16)) {
        logf("filter_req_comp: GetComponentLocked 0x%X / Lua component lookup 0x%X bytes differ (another engine build) -> OFF",
             kRvaFrqNativeComp, kRvaFrqLuaComp);
        return false;
    }
    g_frqNativeComp = (frq_lookup_t)nc;
    g_frqLuaComp = (frq_lookup_t)lc;
    g_frqHints = new std::unordered_map<uint64_t, FrqHint>();
    return true;
}

static void frq_error(const char* what) {
    if (++g_frqErrors <= 20) logf("filter_req_comp: %s (%llu errors)", what, (unsigned long long)g_frqErrors);
    if (g_frqErrors >= 100 && g_frqMode) { g_frqMode = 0; logf("filter_req_comp: 100 errors -> OFF for this session (every filter runs in Lua)"); }
}

// Server thread, at the spatial cache filter invoker, before the Lua call. 1 = answer false here (no Lua call needed),
// 0 = call the Lua filter as before.
static int frq_try(uint64_t a, uint64_t b) {
    const uint64_t L = *(const uint64_t*)a;
    const int ref = *(const int*)(a + 8);
    FrqHint h;
    auto it = g_frqHints->find(a);
    // a "not listed" hint is looked at again every 4,096 calls (a function listed after its cache first called it)
    if (it == g_frqHints->end() || it->second.L != L || it->second.ref != ref || (it->second.name < 0 && ++it->second.negCalls >= 4096)) {
        if (g_frqHints->size() >= 200000) { g_frqHints->clear(); it = g_frqHints->end(); }   // item path finder objects come and go
        if (frq_resolve_seh(a, &h) != 1) { frq_error("could not read a filter's listing"); return 0; }
        h.negCalls = 0;
        g_frqResolves++;
        if (h.name >= 0) g_frqListedSeen++;
        (*g_frqHints)[a] = h;
    } else {
        h = it->second;
    }
    if (h.name < 0) return 0;
    const int listed = frq_listed_seh(a, h.name);
    if (listed != 1) {
        if (listed < 0) frq_error("listing check failed");
        else { g_frqUnlisted++; g_frqHints->erase(a); }                   // no longer listed: resolve again next time
        return 0;
    }
    const int has = frq_has_comp_seh(b, g_frqNames[h.name]);
    if (has < 0) { frq_error("component lookup failed"); return 0; }
    if (has == 2) { g_frqNoEntity++; return 0; }
    if (has == 1) { g_frqHasComp++; return 0; }
    return 1;
}

static void frq_log_line(const char* when) {
    logf("filter_req_comp %s: %llu calls answered here (entity without the component), %llu ran Lua (entity has it), %llu ran Lua "
         "(expired / empty entity); %llu listed filter objects seen, %llu resolves, %llu no longer listed; verify %llu checked, "
         "%llu disagreed; %llu errors",
         when, (unsigned long long)g_frqAnswered, (unsigned long long)g_frqHasComp, (unsigned long long)g_frqNoEntity,
         (unsigned long long)g_frqListedSeen, (unsigned long long)g_frqResolves, (unsigned long long)g_frqUnlisted,
         (unsigned long long)g_frqVerifyN, (unsigned long long)g_frqVerifyBad, (unsigned long long)g_frqErrors);
}
static void frq_tick_log(int64_t nowMs) {                                // every 5 min of real time after the first answer
    if (g_frqLastLogMs < 0) { g_frqLastLogMs = nowMs; logf("filter_req_comp: first call answered here"); return; }
    if (nowMs - g_frqLastLogMs >= 300000) { g_frqLastLogMs = nowMs; frq_log_line("5-min"); }
}
static void frq_summary(FILE* f) {
    if (!g_frqHints) return;
    fprintf(f, "filter_req_comp_mode\t%d\nfilter_req_comp_answered\t%llu\nfilter_req_comp_has_component\t%llu\nfilter_req_comp_no_entity\t%llu\n"
               "filter_req_comp_listed_objects\t%llu\nfilter_req_comp_resolves\t%llu\nfilter_req_comp_unlisted\t%llu\n"
               "filter_req_comp_verify_checked\t%llu\nfilter_req_comp_verify_disagreed\t%llu\nfilter_req_comp_errors\t%llu\n",
            g_frqMode, (unsigned long long)g_frqAnswered, (unsigned long long)g_frqHasComp, (unsigned long long)g_frqNoEntity,
            (unsigned long long)g_frqListedSeen, (unsigned long long)g_frqResolves, (unsigned long long)g_frqUnlisted,
            (unsigned long long)g_frqVerifyN, (unsigned long long)g_frqVerifyBad, (unsigned long long)g_frqErrors);
}
