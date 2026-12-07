// lua_native.h - native C++ versions of hot server-thread Lua functions, plus a timing probe to find them
// (docs\lua_native_ports.md). Own file; stonehearth_expanded.cpp only has the feature flags, the #include, lnat::install(),
// lnat::on_update() at the start of the server Lua update and lnat::summary(). Shared with hook\test\lua_native_test.cpp.
//
// Mechanism. The engine compiles every Lua file with lua_load (CompileScript 0x747B80, via its import table) and runs
// the chunk at once with lua_pcall(L, 0, LUA_MULTRET, 0); no setfenv in between. An IAT hook on lua_load handles the
// files in kFiles below: it keeps the source bytes the engine's reader delivers and wraps the loaded chunk in a C
// closure. That closure runs the chunk (same arguments, errors pass through) and then, on the server state only
// (_radiant.sim present), works on the table the file returned (its class or module table):
//   ports  (ln_<name> = 1): table[field] = a native C closure whose upvalue 1 is the Lua original. Applied only if the
//          Lua function's own source text (its line span, linedefined..lastlinedefined, '\r' ignored) hashes to the text
//          the port was written from, so another version of the file (a mod override, a patched copy) keeps its Lua.
//          At load time, so code that caches the function in a local gets the port too. A port's target must not be a
//          function that one of our Lua fix mods span-checks (same_span ...): the check would see a C function and the
//          fix would stand down. Every port falls back to the Lua original for any input it does not handle exactly.
//          ln_<name> = 2 (verify): the native version runs first, then the Lua original (its result wins); the
//          observable results are compared and both are timed (summary.txt ln_<name>_*).
//   probe  (ln_probe = 1, measurement only): table[field] = a timing wrapper (upvalue 1 = the function it wraps):
//          calls, inclusive and exclusive time (minus the time in other probed functions called inside), max, errors
//          -> lua_native_probe.tsv. Functions our fix mods span-check are wrapped late instead (kLateUpdates server
//          Lua updates after the state's first file, i.e. after every fix has checked them): only callers that look the
//          function up at call time (methods) are counted then. The wrapper runs the function with lua_pcall and
//          re-raises an error with the same error value, so an outer xpcall handler sees the error after the inner
//          frames are gone (only error reports change). Not for functions that yield.
#pragma once
#include <windows.h>
#include <stdint.h>
#include <string.h>
#include <math.h>
#include <string>

struct lua_State;
namespace lnat {

typedef int (*CFn)(lua_State*);
typedef const char* (*Reader)(lua_State*, void*, size_t*);
struct Dbg {                                         // lua_Debug (Lua 5.1, LUA_IDSIZE 60)
    int event; const char* name; const char* namewhat; const char* what; const char* source;
    int currentline; int nups; int linedefined; int lastlinedefined; char short_src[60]; int i_ci;
};
const int REGISTRY = -10000, GLOBALS = -10002, MULTRET = -1;
static inline int upv(int i) { return GLOBALS - i; }
const int T_NIL = 0, T_BOOLEAN = 1, T_NUMBER = 3, T_STRING = 4, T_TABLE = 5, T_FUNCTION = 6, T_USERDATA = 7;

struct Api {
    int (*gettop)(lua_State*); void (*settop)(lua_State*, int); int (*type)(lua_State*, int);
    void (*pushvalue)(lua_State*, int); void (*insert)(lua_State*, int); void (*remove)(lua_State*, int);
    void (*rawget)(lua_State*, int); void (*rawset)(lua_State*, int); void (*rawgeti)(lua_State*, int, int);
    void (*rawseti)(lua_State*, int, int); void (*getfield)(lua_State*, int, const char*); void (*setfield)(lua_State*, int, const char*);
    void (*pushstring)(lua_State*, const char*); void (*pushlstring)(lua_State*, const char*, size_t);
    void (*pushnumber)(lua_State*, double); void (*pushnil)(lua_State*); void (*pushcclosure)(lua_State*, CFn, int);
    void (*call)(lua_State*, int, int); int (*pcall)(lua_State*, int, int, int); int (*error)(lua_State*);
    void (*createtable)(lua_State*, int, int); size_t (*objlen)(lua_State*, int); double (*tonumber)(lua_State*, int);
    int (*toboolean)(lua_State*, int); const char* (*tolstring)(lua_State*, int, size_t*);
    int (*getmetatable)(lua_State*, int); int (*rawequal)(lua_State*, int, int); int (*iscfunction)(lua_State*, int);
    CFn (*tocfunction)(lua_State*, int); void (*getfenv)(lua_State*, int); int (*checkstack)(lua_State*, int);
    int (*getinfo)(lua_State*, const char*, Dbg*); int (*pushthread)(lua_State*); const void* (*topointer)(lua_State*, int);
    int (*ref)(lua_State*, int); void (*unref)(lua_State*, int, int);
    int (*load)(lua_State*, Reader, void*, const char*);   // the real lua_load
    bool get(HMODULE m) {
        if (!m) return false;
#define LN_GET(f, n) *(FARPROC*)&f = GetProcAddress(m, n); if (!f) return false;
        LN_GET(gettop, "lua_gettop") LN_GET(settop, "lua_settop") LN_GET(type, "lua_type") LN_GET(pushvalue, "lua_pushvalue")
        LN_GET(insert, "lua_insert") LN_GET(remove, "lua_remove") LN_GET(rawget, "lua_rawget") LN_GET(rawset, "lua_rawset")
        LN_GET(rawgeti, "lua_rawgeti") LN_GET(rawseti, "lua_rawseti") LN_GET(getfield, "lua_getfield") LN_GET(setfield, "lua_setfield")
        LN_GET(pushstring, "lua_pushstring") LN_GET(pushlstring, "lua_pushlstring") LN_GET(pushnumber, "lua_pushnumber")
        LN_GET(pushnil, "lua_pushnil") LN_GET(pushcclosure, "lua_pushcclosure") LN_GET(call, "lua_call") LN_GET(pcall, "lua_pcall")
        LN_GET(error, "lua_error") LN_GET(createtable, "lua_createtable") LN_GET(objlen, "lua_objlen") LN_GET(tonumber, "lua_tonumber")
        LN_GET(toboolean, "lua_toboolean") LN_GET(tolstring, "lua_tolstring") LN_GET(getmetatable, "lua_getmetatable")
        LN_GET(rawequal, "lua_rawequal") LN_GET(iscfunction, "lua_iscfunction") LN_GET(tocfunction, "lua_tocfunction")
        LN_GET(getfenv, "lua_getfenv") LN_GET(checkstack, "lua_checkstack") LN_GET(getinfo, "lua_getinfo")
        LN_GET(pushthread, "lua_pushthread") LN_GET(topointer, "lua_topointer") LN_GET(ref, "luaL_ref") LN_GET(unref, "luaL_unref")
        LN_GET(load, "lua_load")
#undef LN_GET
        return true;
    }
};
static Api A;

// ---- statistics (server thread writes, the snapshot thread reads: plain 64-bit fields, values may lag)
static int64_t qpc() { LARGE_INTEGER t; QueryPerformanceCounter(&t); return t.QuadPart; }
static double g_tickMs = 0;                          // ms per QPC tick
struct PortStat { int64_t calls, fast, fallback, verified, mismatch, nativeTicks, luaTicks; };

// ---- files and targets ------------------------------------------------------------------------------------------
// One entry per file the hook looks at. `ports`: native versions; `probe`: timing wrappers at load; `late`: timing
// wrappers applied kLateUpdates updates later (functions our fix mods span-check).
enum PortId { P_SCP = 0, P_COUNT };
struct PortDef { const char* field; uint64_t spanHash; CFn fn; int id; const char* name; };
struct FileDef { const char* path; const PortDef* ports; int nPorts; const char* const* probe; const char* const* late; };

static int g_mode[P_COUNT];                          // 0 off, 1 on, 2 verify
static PortStat g_ps[P_COUNT];
static const char* const kPortName[P_COUNT] = { "scp" };
static int g_probe;                                  // ln_probe

// FNV-1a 64 over a source span, '\r' skipped (CRLF and LF copies hash the same)
static uint64_t span_hash(const char* src, size_t n, int first, int last) {
    if (first < 1 || last < first) return 0;
    size_t i = 0; int line = 1;
    while (i < n && line < first) { if (src[i] == '\n') line++; i++; }
    if (line != first) return 0;
    uint64_t h = 1469598103934665603ULL;
    for (; i < n; i++) {
        char c = src[i];
        if (c == '\n') { if (line == last) break; line++; }
        if (c == '\r') continue;
        h ^= (uint8_t)c; h *= 1099511628211ULL;
    }
    return line == last ? h : 0;
}

// ---- helpers -------------------------------------------------------------------------------------------------------
static int call_original(lua_State* L) {             // the Lua original (upvalue 1) with all arguments, all results
    const int n = A.gettop(L);
    A.pushvalue(L, upv(1));
    A.insert(L, 1);
    A.call(L, n, MULTRET);
    return A.gettop(L);
}
static bool raw_field(lua_State* L, int t, const char* k) {   // pushes rawget(t, k); false (nothing pushed) if t is not a table
    if (A.type(L, t) != T_TABLE) return false;
    A.pushstring(L, k);
    A.rawget(L, t < 0 && t > REGISTRY ? t - 1 : t);
    return true;
}

// =====================================================================================================================
// Port P_SCP: PathFinderComponent:set_current_path (stock stonehearth/components/pathfinder/pathfinder_component.lua:293-306)
//   function PathFinderComponent:set_current_path(points, index, stop_index)
//      if points then
//         local active_points = {}
//         for i=index,stop_index do table.insert(active_points, points[i]) end
//         self._sv.current_path = active_points
//      else
//         self._sv.current_path = nil
//      end
//      self.__saved_variables:mark_changed()
//      return self
//   end
// Called on every path point a walker reaches (follow_path / chase_entity / ACE follow_path pursuing_changed_cb).
// Native: the same table (presized; table.insert of a nil is a no-op, so the non-nil values in order), the same
// assignment through lua_setfield (metamethods as the VM's SETTABLE), the same mark_changed call. Handled exactly:
// self a table holding raw _sv (a table) and raw __saved_variables whose mark_changed lookup gives a function (looked
// up before the assignment instead of after: a luabind method lookup, no side effects); points falsy, or a table
// without a metatable with integral index and numeric stop_index (count <= 2^22); the environment's table.insert still
// the C function it was at load. Anything else runs the Lua original.
static CFn g_tinsert;                                // table.insert seen in the original's environment at load

static bool scp_insert_ok(lua_State* L) {            // env(original).table.insert is still the stock C function
    A.getfenv(L, upv(1));
    bool ok = false;
    if (raw_field(L, -1, "table")) {
        if (raw_field(L, -1, "insert")) {
            ok = A.iscfunction(L, -1) && A.tocfunction(L, -1) == g_tinsert && g_tinsert != nullptr;
            A.settop(L, -2);
        }
        A.settop(L, -2);
    }
    A.settop(L, -2);
    return ok;
}

// Returns the number of results, or -1 (stack unchanged) when the input is not one the native version handles.
static int scp_fast(lua_State* L) {
    const int top = A.gettop(L);
    if (top < 1 || A.type(L, 1) != T_TABLE) return -1;
    if (!A.checkstack(L, 8)) return -1;
    const bool truthy = top >= 2 && A.toboolean(L, 2) != 0;
    double i0 = 0, i1 = 0; int count = 0;
    if (truthy) {
        if (A.type(L, 2) != T_TABLE || A.getmetatable(L, 2)) {          // (getmetatable pushes only when it returns 1)
            if (A.type(L, 2) == T_TABLE) A.settop(L, top);
            return -1;
        }
        if (top < 4 || A.type(L, 3) != T_NUMBER || A.type(L, 4) != T_NUMBER) return -1;
        i0 = A.tonumber(L, 3); i1 = A.tonumber(L, 4);
        if (!(i0 == floor(i0)) || i0 < -2147483647.0 || i0 > 2147483647.0) return -1;
        if (i1 != i1) count = 0;                                           // NaN limit: the loop never runs
        else {
            const double last = floor(i1);
            if (last < i0) count = 0;
            else if (last - i0 >= 4194304.0 || last > 2147483647.0) return -1;
            else count = (int)(last - i0) + 1;
        }
        if (!scp_insert_ok(L)) return -1;
    }
    raw_field(L, 1, "_sv");                                                // top+1
    if (A.type(L, top + 1) != T_TABLE) { A.settop(L, top); return -1; }
    raw_field(L, 1, "__saved_variables");                                  // top+2
    const int svt = A.type(L, top + 2);
    if (svt != T_USERDATA && svt != T_TABLE) { A.settop(L, top); return -1; }
    A.getfield(L, top + 2, "mark_changed");                                // top+3
    if (A.type(L, top + 3) != T_FUNCTION) { A.settop(L, top); return -1; }
    if (truthy) {
        A.createtable(L, count, 0);                                        // top+4
        const int t = top + 4;
        int k = 0;
        for (int j = 0; j < count; j++) {
            A.rawgeti(L, 2, (int)i0 + j);
            if (A.type(L, -1) == T_NIL) A.settop(L, -2);
            else A.rawseti(L, t, ++k);
        }
    } else {
        A.pushnil(L);
    }
    A.setfield(L, top + 1, "current_path");                                // self._sv.current_path = value (pops it)
    A.pushvalue(L, top + 3);
    A.pushvalue(L, top + 2);
    A.call(L, 1, 0);                                                       // self.__saved_variables:mark_changed()
    A.settop(L, top);
    A.pushvalue(L, 1);                                                     // return self
    return 1;
}

static bool scp_same(lua_State* L, int a, int b) {    // current_path values after the two versions ran
    const int ta = A.type(L, a), tb = A.type(L, b);
    if (ta != tb) return false;
    if (ta == T_NIL) return true;
    if (ta != T_TABLE || A.rawequal(L, a, b)) return false;              // each call makes a new table
    const size_t n = A.objlen(L, a);
    if (A.objlen(L, b) != n) return false;
    for (size_t i = 1; i <= n; i++) {
        A.rawgeti(L, a, (int)i); A.rawgeti(L, b, (int)i);
        const bool eq = A.rawequal(L, -1, -2) != 0;
        A.settop(L, -3);
        if (!eq) return false;
    }
    A.rawgeti(L, a, (int)n + 1); A.rawgeti(L, b, (int)n + 1);            // nothing past the border either
    const bool tail = A.type(L, -1) == T_NIL && A.type(L, -2) == T_NIL;
    A.settop(L, -3);
    return tail;
}

static int port_set_current_path(lua_State* L) {
    PortStat& st = g_ps[P_SCP];
    st.calls++;
    if (g_mode[P_SCP] != 2) {
        const int r = scp_fast(L);
        if (r >= 0) { st.fast++; return r; }
        st.fallback++;
        return call_original(L);
    }
    // verify: native first, then the Lua original on the same arguments (its assignment and result win)
    const int top = A.gettop(L);
    if (!A.checkstack(L, top + 8)) { st.fallback++; return call_original(L); }
    const int64_t q0 = qpc();
    const int r = scp_fast(L);                                            // leaves the arguments in place
    const int64_t q1 = qpc();
    if (r < 0) { st.fallback++; return call_original(L); }
    A.settop(L, top);
    raw_field(L, 1, "_sv");
    A.getfield(L, -1, "current_path");                                    // top+2: the native table
    A.remove(L, -2);
    const int64_t q2 = qpc();
    A.pushvalue(L, upv(1));
    for (int i = 1; i <= top; i++) A.pushvalue(L, i);
    A.call(L, top, MULTRET);                                              // the Lua original
    const int64_t q3 = qpc();
    const int nres = A.gettop(L) - (top + 1);
    raw_field(L, 1, "_sv");
    A.getfield(L, -1, "current_path");
    A.remove(L, -2);                                                      // top+1+nres+1: the Lua table
    const bool same = scp_same(L, top + 1, A.gettop(L)) && nres == 1 && A.rawequal(L, top + 2, 1);
    A.settop(L, -2);
    A.remove(L, top + 1);
    st.fast++; st.verified++;
    st.nativeTicks += q1 - q0; st.luaTicks += q3 - q2;
    if (!same) { st.mismatch++; }
    return nres;
}

// span hash of stock pathfinder_component.lua:293-306 (stonehearth.smod 1.1.0.949; hook\test\lua_native_test.exe hash)
static const uint64_t kScpHash = 0x0f19cb5677dd7b25ULL;
static const PortDef kPortsPathfinder[] = { { "set_current_path", kScpHash, port_set_current_path, P_SCP, "scp" } };

// ---- probe lists -----------------------------------------------------------------------------------------------------
static const char* const kNone[] = { nullptr };
static const char* const kProbeTT[] = { "set_timer", "_queue_next_timers", nullptr };
static const char* const kLateTT[] = { "set_now", "increment_now", nullptr };
static const char* const kProbePF[] = { "set_current_path", "find_path_to_entity", nullptr };
static const char* const kProbeIF[] = { "find_reachable_entity_type", nullptr };
static const char* const kProbeIS[] = { "__init", "add_found_cb", "_start_item_finder", "_call_found_cbs", "_call_found_cb", "destroy", nullptr };
// late (after our fixes' same_span checks): stonehearth_expanded_aifix pet_friend_scan checks get_friends_nearby,
// is_entity_suspended and has_buff, and stood down when they were wrapped at load (run 20261203_161157)
static const char* const kProbeEnt[] = { "get_world_grid_location", "get_world_location",
                                         "get_entity_data", "get_player_id", "exists_in_world", "get_parent", "get_root_entity", "is_child_of", nullptr };
static const char* const kLateEnt[] = { "is_entity_suspended", "has_buff", nullptr };
static const char* const kLatePet[] = { "get_friends_nearby", nullptr };
static const char* const kLateET[] = { "__init", nullptr };
static const char* const kProbeHap[] = { "_calculate_target_happiness", nullptr };
static const char* const kProbeOSO[] = { "_raycast_base", nullptr };
static const char* const kProbeTer[] = { "_calculate_entity_visible_region", nullptr };
static const char* const kProbeSSS[] = { "_reveal_around_entities", nullptr };
static const char* const kProbeEv[] = { "listen", "listen_once", "trigger", "trigger_async", nullptr };
static const char* const kProbeAIS[] = { "can_acquire_ai_lease", "fast_call_filter_fn", "filter_from_key", "create_spatial_cache", nullptr };
static const char* const kProbeRD[] = { "consider_errand", "_rate_item", "_is_errand_valid", nullptr };
static const char* const kProbeMZ[] = { "get_exposed_blocks", "_add_side_facing_blocks", "_add_top_facing_blocks", "_add_bottom_facing_blocks", nullptr };
static const char* const kProbeAB[] = { "currently_building", nullptr };
static const char* const kProbeAEM[] = { "_get_posture_mapped_action", nullptr };
static const char* const kProbeAPC[] = { "get_postures", nullptr };
static const char* const kProbeBuffs[] = { "has_buff", nullptr };

static const FileDef kFiles[] = {
    { "radiant/controllers/time_tracker_controller.lua", nullptr, 0, kProbeTT, kLateTT },
    { "radiant/controllers/timer_controller.lua", nullptr, 0, kNone, kNone },               // ln_timers only
    { "stonehearth/components/pathfinder/pathfinder_component.lua", kPortsPathfinder, 1, kProbePF, kNone },
    { "stonehearth/components/item_finder/item_finder.lua", nullptr, 0, kProbeIF, kNone },
    { "stonehearth/components/item_finder/item_search.lua", nullptr, 0, kProbeIS, kNone },
    { "radiant/modules/entities.lua", nullptr, 0, kProbeEnt, kLateEnt },
    { "stonehearth/ai/lib/pet_lib.lua", nullptr, 0, kNone, kLatePet },
    { "radiant/modules/effects/effect_tracks.lua", nullptr, 0, kNone, kLateET },
    { "stonehearth/components/happiness/happiness_component.lua", nullptr, 0, kProbeHap, kNone },
    { "stonehearth/ai/observers/open_space_observer.lua", nullptr, 0, kProbeOSO, kNone },
    { "stonehearth/services/server/terrain/terrain_service.lua", nullptr, 0, kProbeTer, kNone },
    { "stonehearth/services/server/static_scenario/static_scenario_service.lua", nullptr, 0, kProbeSSS, kNone },
    { "radiant/modules/events.lua", nullptr, 0, kProbeEv, kNone },
    { "stonehearth/services/server/ai/ai_service.lua", nullptr, 0, kProbeAIS, kNone },
    { "stonehearth/components/buffs/buffs_component.lua", nullptr, 0, kProbeBuffs, kNone },
    { "stonehearth_ace/services/server/inventory/restock_director.lua", nullptr, 0, kProbeRD, kNone },
    { "stonehearth_ace/monkey_patches/ace_mining_zone_component.lua", nullptr, 0, kProbeMZ, kNone },
    { "stonehearth_ace/monkey_patches/ace_building.lua", nullptr, 0, kProbeAB, kNone },
    { "stonehearth_ace/monkey_patches/ace_effect_manager.lua", nullptr, 0, kProbeAEM, kNone },
    { "stonehearth_ace/monkey_patches/ace_posture_component.lua", nullptr, 0, kProbeAPC, kNone },
};
const int kNumFiles = (int)(sizeof(kFiles) / sizeof(kFiles[0]));

static int match_file(const char* chunk) {           // chunk name ends with a target path at a path boundary
    if (!chunk) return -1;
    const size_t n = strlen(chunk);
    for (int f = 0; f < kNumFiles; f++) {
        const size_t m = strlen(kFiles[f].path);
        if (n < m || strcmp(chunk + n - m, kFiles[f].path) != 0) continue;
        if (n == m) return f;
        const char c = chunk[n - m - 1];
        if (c == '@' || c == '/' || c == '\\' || c == '=') return f;
    }
    return -1;
}

// ---- probe -----------------------------------------------------------------------------------------------------------
struct ProbeStat { char name[96]; int64_t calls, incl, excl, maxTicks, errors; };
static const int kMaxProbes = 128;
static ProbeStat g_pr[kMaxProbes];
static volatile LONG g_nPr;
static thread_local int t_depth;
static thread_local int64_t t_child[64];

static int probe_slot(const char* file, const char* field) {
    for (int i = 0; i < g_nPr; i++) {
        const char* s = strrchr(file, '/');
        char nm[96]; _snprintf_s(nm, _TRUNCATE, "%s:%s", s ? s + 1 : file, field);
        if (!strcmp(g_pr[i].name, nm)) return i;
    }
    const LONG i = InterlockedIncrement(&g_nPr) - 1;
    if (i >= kMaxProbes) { InterlockedDecrement(&g_nPr); return -1; }
    const char* s = strrchr(file, '/');
    _snprintf_s(g_pr[i].name, _TRUNCATE, "%s:%s", s ? s + 1 : file, field);
    return (int)i;
}

static int probe_call(lua_State* L) {
    const int slot = (int)A.tonumber(L, upv(2));
    const int n = A.gettop(L);
    A.pushvalue(L, upv(1));
    A.insert(L, 1);
    const int d = t_depth++;
    if (d < 64) t_child[d] = 0;
    const int64_t t0 = qpc();
    const int rc = A.pcall(L, n, MULTRET, 0);
    const int64_t dt = qpc() - t0;
    t_depth--;
    if (slot >= 0 && slot < kMaxProbes) {
        ProbeStat& p = g_pr[slot];
        p.calls++; p.incl += dt;
        p.excl += dt - (d < 64 ? t_child[d] : 0);
        if (dt > p.maxTicks) p.maxTicks = dt;
        if (rc) p.errors++;
    }
    if (d > 0 && d - 1 < 64) t_child[d - 1] += dt;
    if (rc) return A.error(L);                       // the same error value, re-raised
    return A.gettop(L);
}

// table at index t: wrap each named field that holds a function
static int wrap_probes(lua_State* L, int t, const char* file, const char* const* fields) {
    int k = 0;
    for (int i = 0; fields && fields[i]; i++) {
        if (g_mode[P_SCP] && !strcmp(fields[i], "set_current_path")) continue;   // the port's verify mode times it
        A.pushstring(L, fields[i]);
        A.rawget(L, t);
        if (A.type(L, -1) != T_FUNCTION) { A.settop(L, -2); continue; }
        const int slot = probe_slot(file, fields[i]);
        if (slot < 0) { A.settop(L, -2); continue; }
        A.pushnumber(L, slot);
        A.pushcclosure(L, probe_call, 2);
        A.pushstring(L, fields[i]);
        A.insert(L, -2);
        A.rawset(L, t);
        k++;
    }
    return k;
}

// ---- timer attribution (ln_timers = 1, measurement only) -------------------------------------------------------------
// Splits the time under TimeTracker:set_now (the fired timers' callbacks) by callback. The key is where the callback
// function was defined (source:line from lua_getinfo ">S"; a C function by its address), so every timer made by one
// line of game code adds into one row; the first `reason` string set_timer saw for that key is kept for reading.
//   non-persistent timers: TimeTracker:set_timer(reason, duration, fn, repeating, persistent) (time_tracker_controller.lua)
//     is wrapped; a function fn (argument 4) is replaced by a timing C closure (upvalue 1 = fn, 2 = the row) before
//     the original runs, so the engine's NonPersistentTimer holds and calls the wrapper. It calls fn with lua_call:
//     same arguments, same results, errors pass through unchanged (an errored call is counted, not timed).
//   persistent timers (persistent = true): fn is saved with the timer controller, so it is never replaced. Instead
//     TimerController:fire (radiant/controllers/timer_controller.lua) is timed, keyed by self._sv._fn read before the
//     call (a saved binding, not a function: one "binding" row; no _fn: "no fn").
// Visible change: one C frame more in an error traceback of a non-persistent callback. Server state only.
// -> lua_native_timers.tsv (rows by time, descending) and summary.txt ln_timers_*.
struct TimerStat { const void* key; int line; char name[80]; char reason[64];
                   int64_t npMade, pMade, fires, ticks, maxTicks, baseFires, baseTicks; };
static const int kMaxTimerRows = 256;                // the last row collects the overflow
static TimerStat g_tr[kMaxTimerRows];
static int g_nTr;
static int g_trIdx[1024];                            // open addressing on (key, line) -> row + 1
static int g_timers;                                 // ln_timers
static int64_t g_trWrapped, g_trBound;               // non-persistent callbacks wrapped; persistent timers made
static bool g_trBaseSet; static uint64_t g_trBaseTicks;

static int timer_row(const void* key, int line, const char* name, lua_State* L, int reasonIdx) {
    uint32_t h = (uint32_t)(((uintptr_t)key >> 3) * 2654435761u) ^ (uint32_t)(line * 40503);
    for (int probe = 0; probe < 1024; probe++) {
        const int i = (int)((h + (uint32_t)probe) & 1023);
        const int r = g_trIdx[i];
        if (r == 0) {
            if (g_nTr >= kMaxTimerRows - 1) return kMaxTimerRows - 1;
            const int row = g_nTr++;
            TimerStat& s = g_tr[row];
            s.key = key; s.line = line;
            strncpy_s(s.name, name, _TRUNCATE);
            if (L && reasonIdx && A.type(L, reasonIdx) == T_STRING) {
                size_t n = 0; const char* rs = A.tolstring(L, reasonIdx, &n);
                if (rs) strncpy_s(s.reason, rs, _TRUNCATE);
            }
            g_trIdx[i] = row + 1;
            return row;
        }
        if (g_tr[r - 1].key == key && g_tr[r - 1].line == line) return r - 1;
    }
    return kMaxTimerRows - 1;
}

// the row of the value at idx (a function, a binding or nil); idx must be an absolute index
static int timer_row_of(lua_State* L, int idx, int reasonIdx) {
    const int t = A.type(L, idx);
    if (t == T_NIL) return timer_row((const void*)2, -3, "(no fn)", nullptr, 0);
    if (t != T_FUNCTION) return timer_row((const void*)1, -2, "(binding: radiant.invoke)", nullptr, 0);
    char nm[80];
    if (A.iscfunction(L, idx)) {
        const void* p = (const void*)A.tocfunction(L, idx);
        _snprintf_s(nm, _TRUNCATE, "[C] %p", p);
        return timer_row(p, -1, nm, L, reasonIdx);
    }
    Dbg ar; memset(&ar, 0, sizeof(ar));
    A.pushvalue(L, idx);
    if (!A.getinfo(L, ">S", &ar) || !ar.source) return timer_row((const void*)3, -4, "(no info)", nullptr, 0);
    _snprintf_s(nm, _TRUNCATE, "%s:%d", ar.short_src, ar.linedefined);
    return timer_row(ar.source, ar.linedefined, nm, L, reasonIdx);
}

static void timer_add(int row, int64_t dt) {
    TimerStat& s = g_tr[row];
    s.ticks += dt;
    if (dt > s.maxTicks) s.maxTicks = dt;
}

static int tt_fire(lua_State* L) {                   // upvalues: 1 the callback, 2 its row
    const int row = (int)A.tonumber(L, upv(2));
    const int n = A.gettop(L);
    A.pushvalue(L, upv(1));
    A.insert(L, 1);
    if (row >= 0 && row < kMaxTimerRows) g_tr[row].fires++;
    const int64_t t0 = qpc();
    A.call(L, n, MULTRET);                           // errors pass through unchanged
    if (row >= 0 && row < kMaxTimerRows) timer_add(row, qpc() - t0);
    return A.gettop(L);
}

static int tt_set_timer(lua_State* L) {              // upvalue 1: TimeTracker.set_timer as it was
    const int n = A.gettop(L);
    if (n >= 4 && A.checkstack(L, 6)) {
        const bool persistent = n >= 6 && A.toboolean(L, 6);
        if (persistent) {
            g_tr[timer_row_of(L, 4, 2)].pMade++;
            g_trBound++;
        } else if (A.type(L, 4) == T_FUNCTION) {
            const int row = timer_row_of(L, 4, 2);
            g_tr[row].npMade++;
            g_trWrapped++;
            A.pushvalue(L, 4);
            A.pushnumber(L, row);
            A.pushcclosure(L, tt_fire, 2);
            A.insert(L, 4);                          // the wrapper at 4, fn moves to 5
            A.remove(L, 5);
        }
    }
    return call_original(L);
}

static int tc_fire(lua_State* L) {                   // upvalue 1: TimerController.fire as it was
    int row = -1;
    if (A.gettop(L) >= 1 && A.checkstack(L, 4) && raw_field(L, 1, "_sv")) {
        if (raw_field(L, -1, "_fn")) { row = timer_row_of(L, A.gettop(L), 0); A.settop(L, -2); }
        A.settop(L, -2);
    }
    if (row < 0) return call_original(L);
    g_tr[row].fires++;
    const int64_t t0 = qpc();
    const int nres = call_original(L);
    timer_add(row, qpc() - t0);
    return nres;
}

static const char kTrackerFile[] = "radiant/controllers/time_tracker_controller.lua";
static const char kTimerFile[] = "radiant/controllers/timer_controller.lua";
static int wrap_timers(lua_State* L, int t, const char* path) {
    const char* field; CFn fn;
    if (!strcmp(path, kTrackerFile)) { field = "set_timer"; fn = tt_set_timer; }
    else if (!strcmp(path, kTimerFile)) { field = "fire"; fn = tc_fire; }
    else return 0;
    A.pushstring(L, field);
    A.rawget(L, t);
    if (A.type(L, -1) != T_FUNCTION) { A.settop(L, -2); return 0; }
    A.pushcclosure(L, fn, 1);                        // upvalue 1 = the function as it was
    A.pushstring(L, field);
    A.insert(L, -2);
    A.rawset(L, t);
    return 1;
}

// ---- ports -------------------------------------------------------------------------------------------------------------
#define logf_ln logf
static const char* g_srcNow; static size_t g_srcLen;  // source of the file being processed (apply_ports)

static int apply_ports(lua_State* L, int t, const FileDef& fd) {
    int k = 0;
    for (int i = 0; i < fd.nPorts; i++) {
        const PortDef& pd = fd.ports[i];
        const int id = pd.id;
        if (id < 0 || id >= P_COUNT || !g_mode[id]) continue;
        A.pushstring(L, pd.field);
        A.rawget(L, t);
        if (A.type(L, -1) != T_FUNCTION || A.iscfunction(L, -1)) {
            logf_ln("lua_native: %s: %s.%s is not a Lua function: port not applied", pd.name, fd.path, pd.field);
            A.settop(L, -2); continue;
        }
        Dbg ar; memset(&ar, 0, sizeof(ar));
        A.pushvalue(L, -1);
        A.getinfo(L, ">S", &ar);                     // pops the function
        const uint64_t h = span_hash(g_srcNow, g_srcLen, ar.linedefined, ar.lastlinedefined);
        if (h != pd.spanHash) {
            logf_ln("lua_native: %s: %s lines %d-%d hash %016llx, expected %016llx: not the stock text, port not applied",
                    pd.name, fd.path, ar.linedefined, ar.lastlinedefined, (unsigned long long)h, (unsigned long long)pd.spanHash);
            A.settop(L, -2); continue;
        }
        if (id == P_SCP) {                           // remember the environment's table.insert (the stock C function)
            A.getfenv(L, -1);
            g_tinsert = nullptr;
            if (raw_field(L, -1, "table")) {
                if (raw_field(L, -1, "insert")) { if (A.iscfunction(L, -1)) g_tinsert = A.tocfunction(L, -1); A.settop(L, -2); }
                A.settop(L, -2);
            }
            A.settop(L, -2);
            if (!g_tinsert) { logf_ln("lua_native: scp: table.insert not found in the environment: port not applied"); A.settop(L, -2); continue; }
        }
        A.pushcclosure(L, pd.fn, 1);                 // upvalue 1 = the Lua original
        A.pushstring(L, pd.field);
        A.insert(L, -2);
        A.rawset(L, t);
        logf_ln("lua_native: %s: %s.%s (lines %d-%d) -> native%s", pd.name, fd.path, pd.field, ar.linedefined, ar.lastlinedefined,
                g_mode[id] == 2 ? " (VERIFY)" : "");
        k++;
    }
    return k;
}

// ---- late probes -------------------------------------------------------------------------------------------------------
static lua_State* g_mainL;                           // server state's main thread (latest server state)
static const void* g_mainG;                          // its globals table (a new value = a new server state)
static int g_lateRef[kNumFiles];                     // registry refs of the files' tables in g_mainL (0 = none)
static int g_updates;                                // server Lua updates since g_mainL was (re)set
static bool g_lateDone;
const int kLateUpdates = 100;

// ---- the lua_load hook -------------------------------------------------------------------------------------------------
typedef int (*load_t)(lua_State*, Reader, void*, const char*);
static load_t g_loadOrig;
struct RdCtx { Reader rd; void* data; std::string* buf; };
static const char* rd_wrap(lua_State* L, void* ud, size_t* sz) {
    RdCtx* c = (RdCtx*)ud;
    const char* p = c->rd(L, c->data, sz);
    if (p && *sz) c->buf->append(p, *sz);
    return p;
}

static bool is_server(lua_State* L) {                // _radiant.sim exists (raw lookups, no metamethods)
    A.pushstring(L, "_radiant");
    A.rawget(L, GLOBALS);
    bool r = false;
    if (A.type(L, -1) == T_TABLE) {
        A.pushstring(L, "sim");
        A.rawget(L, -2);
        r = A.type(L, -1) != T_NIL;
        A.settop(L, -2);
    }
    A.settop(L, -2);
    return r;
}

static volatile LONG g_chunksSeen, g_chunksServer;
static int chunk_run(lua_State* L) {                 // upvalues: 1 chunk, 2 source text, 3 file index
    const int n = A.gettop(L);
    A.pushvalue(L, upv(1));
    A.insert(L, 1);
    A.call(L, n, MULTRET);                           // errors pass through unchanged
    const int nres = A.gettop(L);
    const int f = (int)A.tonumber(L, upv(3));
    if (nres < 1 || A.type(L, 1) != T_TABLE || f < 0 || f >= kNumFiles || !A.checkstack(L, 12) || !is_server(L)) return nres;
    InterlockedIncrement(&g_chunksServer);
    const FileDef& fd = kFiles[f];
    size_t len = 0;
    g_srcNow = A.tolstring(L, upv(2), &len); g_srcLen = len;
    const int t = 1;
    int ported = fd.nPorts ? apply_ports(L, t, fd) : 0;
    int probed = g_probe ? wrap_probes(L, t, fd.path, fd.probe) : 0;
    const int timed = g_timers ? wrap_timers(L, t, fd.path) : 0;   // after the probe: times the probe wrapper too
    g_srcNow = nullptr; g_srcLen = 0;
    // main thread of the server state: remember it (and the table, for the late probes). A file of another state
    // loading on a coroutine disarms the late probes (the old main thread may be gone).
    const bool mainThread = A.pushthread(L) == 1;
    A.settop(L, -2);
    A.pushvalue(L, GLOBALS);
    const void* g = A.topointer(L, -1);
    A.settop(L, -2);
    if (mainThread) {
        if (g != g_mainG || L != g_mainL) {
            g_mainL = L; g_mainG = g; g_updates = 0; g_lateDone = false;
            for (int i = 0; i < kNumFiles; i++) g_lateRef[i] = 0;
        }
        if (g_probe && fd.late && fd.late[0]) {
            A.pushvalue(L, t);
            g_lateRef[f] = A.ref(L, REGISTRY);
        }
    } else if (g != g_mainG) {
        g_mainL = nullptr; g_mainG = g;
    }
    if (ported || probed || timed) logf_ln("lua_native: %s: %d port(s), %d probe(s), %d timer wrapper(s)", fd.path, ported, probed, timed);
    return nres;
}

static int hk_load(lua_State* L, Reader rd, void* data, const char* chunk) {
    const int f = match_file(chunk);
    if (f < 0) return g_loadOrig(L, rd, data, chunk);
    InterlockedIncrement(&g_chunksSeen);
    std::string buf;
    RdCtx c{ rd, data, &buf };
    const int r = g_loadOrig(L, rd_wrap, &c, chunk);
    if (r != 0) return r;
    if (!A.checkstack(L, 4)) return r;
    A.pushlstring(L, buf.data(), buf.size());        // upvalue 2: the source text
    A.pushnumber(L, f);                              // upvalue 3: the file
    A.pushcclosure(L, chunk_run, 3);                 // upvalue 1: the chunk (below them)
    return r;
}

// at the start of every server Lua update (outside Lua): late probes once the state has run kLateUpdates updates
static void on_update() {
    if (!g_probe || g_lateDone || !g_mainL) return;
    if (++g_updates < kLateUpdates) return;
    g_lateDone = true;
    lua_State* L = g_mainL;
    if (!A.checkstack(L, 8)) return;
    const int top = A.gettop(L);
    int k = 0;
    for (int f = 0; f < kNumFiles; f++) {
        if (!g_lateRef[f]) continue;
        A.rawgeti(L, REGISTRY, g_lateRef[f]);
        if (A.type(L, -1) == T_TABLE) k += wrap_probes(L, A.gettop(L), kFiles[f].path, kFiles[f].late);
        A.settop(L, top);
        A.unref(L, REGISTRY, g_lateRef[f]);
        g_lateRef[f] = 0;
    }
    logf_ln("lua_native: late probes applied after %d server updates: %d", kLateUpdates, k);
}

// probe: ln_probe; modes: ln_<port> (index = PortId); timers: ln_timers
static void install(HMODULE eng, HMODULE lua, int probe, const int* modes, int timers) {
    g_probe = probe ? 1 : 0;
    g_timers = timers ? 1 : 0;
    bool any = g_probe != 0 || g_timers != 0;
    for (int i = 0; i < P_COUNT; i++) { g_mode[i] = modes[i] < 0 ? 0 : (modes[i] > 2 ? 2 : modes[i]); any = any || g_mode[i]; }
    if (!any) return;
    LARGE_INTEGER fq; QueryPerformanceFrequency(&fq); g_tickMs = 1000.0 / (double)fq.QuadPart;
    if (!A.get(lua)) { logf_ln("lua_native: a lua-5.1.5.dll export is missing: OFF"); g_probe = g_timers = 0; memset(g_mode, 0, sizeof(g_mode)); return; }
    if (!patch_iat(eng, "lua-5.1.5.dll", "lua_load", (void*)hk_load, (void**)&g_loadOrig) || !g_loadOrig) {
        logf_ln("lua_native: engine import lua_load not found: OFF"); g_probe = g_timers = 0; memset(g_mode, 0, sizeof(g_mode)); return;
    }
    logf_ln("lua_native: lua_load hooked (probe %s, scp %d, timers %s)", g_probe ? "on" : "off", g_mode[P_SCP], g_timers ? "on" : "off");
}

// lua_native_timers.tsv + summary lines; the per-tick figures count from the first snapshot with game ticks
static void timers_summary(FILE* f, uint64_t gameTicks) {
    static int order[kMaxTimerRows];
    int n = 0;
    const int used = g_nTr < kMaxTimerRows - 1 ? g_nTr : kMaxTimerRows - 1;
    for (int i = 0; i < used; i++) order[n++] = i;
    const TimerStat& ov = g_tr[kMaxTimerRows - 1];   // the overflow row, when callbacks did not fit
    if (ov.npMade || ov.pMade || ov.fires) order[n++] = kMaxTimerRows - 1;
    if (!g_trBaseSet && gameTicks > 0) {
        g_trBaseSet = true; g_trBaseTicks = gameTicks;
        for (int i = 0; i < kMaxTimerRows; i++) { g_tr[i].baseFires = g_tr[i].fires; g_tr[i].baseTicks = g_tr[i].ticks; }
    }
    const uint64_t ticks = g_trBaseSet ? gameTicks - g_trBaseTicks : 0;
    const double div = ticks ? (double)ticks : 1.0;
    int64_t fires = 0, tk = 0;
    for (int k = 0; k < n; k++) { const TimerStat& s = g_tr[order[k]]; fires += s.fires - s.baseFires; tk += s.ticks - s.baseTicks; }
    fprintf(f, "ln_timers\t%d\nln_timers_rows\t%d\nln_timers_ticks\t%llu\nln_timers_wrapped\t%lld\nln_timers_persistent_made\t%lld\n"
               "ln_timers_fires\t%lld\nln_timers_fire_ms\t%.1f\nln_timers_ms_per_tick\t%.3f\n",
            g_timers, n, (unsigned long long)ticks, (long long)g_trWrapped, (long long)g_trBound, (long long)fires,
            tk * g_tickMs, tk * g_tickMs / div);
    FILE* p = open_run_file(L"lua_native_timers.tsv", L"w");
    if (!p) return;
    for (int i = 1; i < n; i++) {                    // by time since the base, descending
        const int x = order[i]; int j = i - 1;
        const int64_t tx = g_tr[x].ticks - g_tr[x].baseTicks;
        while (j >= 0 && g_tr[order[j]].ticks - g_tr[order[j]].baseTicks < tx) { order[j + 1] = order[j]; j--; }
        order[j + 1] = x;
    }
    fprintf(p, "callback\tfirst_reason\tnonpersistent_made\tpersistent_made\tfires\tfires_per_tick\tms\tms_per_tick\tus_per_fire\tmax_ms\n");
    for (int i = 0; i < n; i++) {
        const TimerStat& s = g_tr[order[i]];
        const int64_t fi = s.fires - s.baseFires, t = s.ticks - s.baseTicks;
        fprintf(p, "%s\t%s\t%lld\t%lld\t%lld\t%.3f\t%.1f\t%.4f\t%.2f\t%.3f\n", order[i] == kMaxTimerRows - 1 ? "(more callbacks)" : s.name,
                s.reason, (long long)s.npMade, (long long)s.pMade, (long long)fi, fi / div, t * g_tickMs, t * g_tickMs / div,
                fi ? t * g_tickMs * 1000.0 / (double)fi : 0.0, s.maxTicks * g_tickMs);
    }
    fclose(p);
}

static void summary(FILE* f, uint64_t gameTicks) {
    if (g_timers) timers_summary(f, gameTicks);
    fprintf(f, "ln_probe\t%d\nln_files_seen\t%ld\nln_files_server\t%ld\n", g_probe, g_chunksSeen, g_chunksServer);
    for (int i = 0; i < P_COUNT; i++) {
        const PortStat& s = g_ps[i];
        const char* n = kPortName[i];
        fprintf(f, "ln_%s\t%d\nln_%s_calls\t%lld\nln_%s_fast\t%lld\nln_%s_fallback\t%lld\nln_%s_verified\t%lld\nln_%s_mismatches\t%lld\n"
                   "ln_%s_native_ms\t%.1f\nln_%s_lua_ms\t%.1f\n",
                n, g_mode[i], n, (long long)s.calls, n, (long long)s.fast, n, (long long)s.fallback, n, (long long)s.verified,
                n, (long long)s.mismatch, n, s.nativeTicks * g_tickMs, n, s.luaTicks * g_tickMs);
    }
    if (!g_probe) return;
    FILE* p = open_run_file(L"lua_native_probe.tsv", L"w");
    if (!p) return;
    const int n = g_nPr < kMaxProbes ? (int)g_nPr : kMaxProbes;
    int order[kMaxProbes];
    for (int i = 0; i < n; i++) order[i] = i;
    for (int i = 1; i < n; i++) {                    // by exclusive time, descending
        const int x = order[i]; int j = i - 1;
        while (j >= 0 && g_pr[order[j]].excl < g_pr[x].excl) { order[j + 1] = order[j]; j--; }
        order[j + 1] = x;
    }
    fprintf(p, "function\tcalls\tincl_ms\texcl_ms\tincl_us_per_call\texcl_us_per_call\tmax_ms\terrors\n");
    for (int i = 0; i < n; i++) {
        const ProbeStat& s = g_pr[order[i]];
        const double c = s.calls ? (double)s.calls : 1.0;
        fprintf(p, "%s\t%lld\t%.1f\t%.1f\t%.2f\t%.2f\t%.3f\t%lld\n", s.name, (long long)s.calls, s.incl * g_tickMs, s.excl * g_tickMs,
                s.incl * g_tickMs * 1000.0 / c, s.excl * g_tickMs * 1000.0 / c, s.maxTicks * g_tickMs, (long long)s.errors);
    }
    fclose(p);
}

}  // namespace lnat
