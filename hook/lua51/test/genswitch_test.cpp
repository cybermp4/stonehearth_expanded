// genswitch_test.cpp - the player's "Generational Lua GC" switch (export radiant_gc_setmode; lgc.c gen_applymode /
// luaC_genapply; docs\lua_generational_gc.md "Player option"). One Lua state is driven the engine's way (Lua runs with the
// GC gate closed, the idle loop opens it and calls lua_gc STEP) through the hook's calls:
//   1 load    setmode(1) BEFORE the state is made (the hook's gate open while a later save loads), heap > 16 MB
//             -> must stay incremental (no entry, no young collection)
//   2 play    setmode(1) again (the hook's 10 s tick while the game runs) -> enters gen mode, young collections run
//   3 off     setmode(0) (the player turns it off) -> leaves gen mode, no more young collections, incremental atomics again
//   4 on      setmode(1) -> enters again
//   5 fullgc  lua_gc COLLECT in gen mode (the game's save) -> still gen mode afterwards (young collections continue)
//   6 off     setmode(0) -> leaves again
//   7 small   a second state, gate moved after it was made but its heap < 16 MB -> stays incremental
// Correctness: the same workload on a reference state with the switch off all along must end with the same surviving
// objects and the same finalized userdata, each finalized exactly once (the gendebug build also checks the heap after
// every young collection and every atomic()).
//   genswitch_test.exe <lua dll>
// Mutants (build_gendebug, RADIANT_LUA_GENBREAK): 12 = epoch ignored -> phase 1 FAILS; 13 = "off" ignored -> phase 3
// FAILS; 11 = minor mode left without minor2inc -> the heap checker aborts. Exit 0 PASS / SKIP, 1 FAIL, 2 setup error.
#include <windows.h>
#include <cstdio>
#include <cstdint>
#include <cstring>
#include <string>
struct lua_State;
#define API(ret, name, args) typedef ret (*name##_t) args; static name##_t p_##name;
API(lua_State*, luaL_newstate, (void))
API(void, luaL_openlibs, (lua_State*))
API(int, luaL_loadbuffer, (lua_State*, const char*, size_t, const char*))
API(int, lua_pcall, (lua_State*, int, int, int))
API(const char*, lua_tolstring, (lua_State*, int, size_t*))
API(void, lua_settop, (lua_State*, int))
API(void, lua_close, (lua_State*))
API(int, lua_gc, (lua_State*, int, int))
API(void, lua_pushinteger, (lua_State*, ptrdiff_t))
API(int, radiant_gc_setmode, (int))
static HMODULE g_dll;
template <class T> static bool res(T& p, const char* n) { p = (T)GetProcAddress(g_dll, n); if (!p) printf("MISSING EXPORT %s\n", n); return p != nullptr; }
enum { GCCOLLECT = 2, GCCOUNT = 3, GCSTEP = 5, GCSETPAUSE = 6, GCSETSTEPMUL = 7, GCGATE = 8 };

// src\lradiant_stats.c RadiantGCSlot / RadiantGCStats, version 5
struct GcSlot { const void* g; unsigned long tid, closed; unsigned long long n, ticks, maxticks, hist[8];
                unsigned long long kn[4], kticks[4], kmax[4], khist[4][8]; unsigned gckind, pad;
                unsigned long long totalbytes, genbase, genpromoted;
                unsigned long long yph[6], yswept, yfreed, ytrig_idle, ytrig_alloc, ytouched, ytouchedslots, ythreads, ycards,
                                   yregtouched, yyoungbytes;
                unsigned long long yreghash, yregslots, ytmupending, ytmumax, yfinalized, yfinticks, yregresizes;
                unsigned long long peakbytes, genenter, genleave; };
struct GcStats { unsigned version, flags; long long qpf; unsigned long long dropped; GcSlot slot[16]; };
static const GcStats* (*p_radiant_gcstats)();

static const char* kScript = R"LUA(
local seed = ...
math.randomseed(seed)
keep, fin, nextid = {}, {}, 0
alive = setmetatable({}, {__mode = 'k'})
local function mkud(id)
  local u = newproxy(true)
  getmetatable(u).__gc = function() fin[id] = (fin[id] or 0) + 1 end
  return u
end
function grow(n)  -- long-lived objects (the town)
  for i = 1, n do
    nextid = nextid + 1
    local id = nextid
    local t = { id = id, s = 'k' .. id, pad = { id, id * 2, id * 3 } }
    if id % 4 == 0 then t.ud = mkud(id) end
    keep[#keep + 1] = t
    alive[t] = id
  end
end
function churn(n, p)  -- short-lived objects; some hang off old ones (old -> young), a few stay; a fraction p of the town dies
  for i = 1, n do
    nextid = nextid + 1
    local id = nextid
    local t = { id = id, s = 'c' .. (id % 1000) }
    if id % 8 == 0 then t.ud = mkud(id) end
    local r = math.random()
    if r < 0.02 then local k = keep[math.random(#keep)]; if k then k.child = t; alive[t] = id end
    elseif r < 0.021 then keep[#keep + 1] = t; alive[t] = id end
  end
  for i = 1, #keep do if keep[i] and math.random() < p then keep[i] = false end end
end
function report()
  local ids, sa = {}, 0
  for t, id in pairs(alive) do ids[#ids + 1] = id end
  table.sort(ids)
  for i = 1, #ids do sa = (sa * 31 + ids[i]) % 2147483647 end
  local f, sf, dup = {}, 0, 0
  for id, c in pairs(fin) do f[#f + 1] = id; if c ~= 1 then dup = dup + 1 end end
  table.sort(f)
  for i = 1, #f do sf = (sf * 31 + f[i]) % 2147483647 end
  return 'live ' .. #ids .. ' ' .. sa .. ' finalized ' .. #f .. ' ' .. sf .. ' twice ' .. dup
end
)LUA";

static std::string call(lua_State* L, const char* code, int a1 = -1) {
    if (p_luaL_loadbuffer(L, code, strlen(code), "t")) { std::string e = p_lua_tolstring(L, -1, nullptr); p_lua_settop(L, 0); return "LOADERR " + e; }
    int n = 0;
    if (a1 >= 0) { p_lua_pushinteger(L, a1); n++; }
    if (p_lua_pcall(L, n, 1, 0)) { std::string e = p_lua_tolstring(L, -1, nullptr); p_lua_settop(L, 0); return "ERR " + e; }
    const char* s = p_lua_tolstring(L, -1, nullptr); std::string r = s ? s : ""; p_lua_settop(L, 0); return r;
}
static lua_State* make(int seed) {
    lua_State* L = p_luaL_newstate(); p_luaL_openlibs(L);
    p_lua_gc(L, GCSETPAUSE, 125); p_lua_gc(L, GCSETSTEPMUL, 400);  // the engine's config (lua.gc_step_pause / gc_step_mul)
    p_lua_gc(L, GCGATE, 1);                                 // the engine keeps the gate closed between its own steps
    std::string e = call(L, kScript, seed);
    if (!e.empty()) { printf("script: %s\n", e.c_str()); exit(2); }
    return L;
}
static void idle(lua_State* L) {                            // the engine's idle GC (0xC74010): gate open, STEP(5) until the
                                                            // budget is spent or a cycle ends, gate closed
    p_lua_gc(L, GCGATE, 0);
    for (int k = 0; k < 3000; k++) if (p_lua_gc(L, GCSTEP, 5) == 1) break;
    p_lua_gc(L, GCGATE, 1);
}
static void tick(lua_State* L, int n) {                    // one tick of play: Lua runs, then idle time
    std::string e = call(L, n > 0 ? "churn(20000, 0.002)" : "grow(2000)");
    if (!e.empty()) { printf("churn: %s\n", e.c_str()); exit(2); }
    idle(L);
}
static void fullgc(lua_State* L) { p_lua_gc(L, GCGATE, 0); p_lua_gc(L, GCCOLLECT, 0); p_lua_gc(L, GCGATE, 1); }
static const GcSlot* slot(lua_State* L) {                   // global_State follows the main thread's lua_State (lstate.c LG)
    const GcStats* s = p_radiant_gcstats();
    for (int i = 0; i < 16; i++) {
        const uint8_t* g = (const uint8_t*)s->slot[i].g;
        if (g && !s->slot[i].closed && g > (const uint8_t*)L && g < (const uint8_t*)L + 4096) return &s->slot[i];
    }
    static GcSlot none = {};
    return &none;
}
static int fails = 0;
static void check(bool c, const char* phase, const char* what, const GcSlot* s) {
    printf("%-7s %-58s %s  (enter %llu leave %llu young %llu atomic %llu, heap %.1f MB)\n", phase, what, c ? "ok" : "FAILED",
           s->genenter, s->genleave, s->kn[1], s->n, s->totalbytes / 1048576.0);
    if (!c) fails++;
}
// the same calls on both states: the workload must not depend on the mode
static const int kPhase[7] = { 40, 60, 40, 60, 40, 40, 0 };

int main(int argc, char** argv) {
    if (argc < 2) { printf("usage: genswitch_test <lua dll>\n"); return 2; }
    g_dll = LoadLibraryA(argv[1]); if (!g_dll) { printf("load failed\n"); return 2; }
    bool ok = true;
    ok &= res(p_luaL_newstate, "luaL_newstate"); ok &= res(p_luaL_openlibs, "luaL_openlibs"); ok &= res(p_luaL_loadbuffer, "luaL_loadbuffer");
    ok &= res(p_lua_pcall, "lua_pcall"); ok &= res(p_lua_tolstring, "lua_tolstring"); ok &= res(p_lua_settop, "lua_settop");
    ok &= res(p_lua_close, "lua_close"); ok &= res(p_lua_gc, "lua_gc"); ok &= res(p_lua_pushinteger, "lua_pushinteger");
    if (!ok) return 2;
    p_radiant_gc_setmode = (radiant_gc_setmode_t)GetProcAddress(g_dll, "radiant_gc_setmode");
    p_radiant_gcstats = (const GcStats* (*)())GetProcAddress(g_dll, "radiant_gcstats");
    if (!p_radiant_gc_setmode || !p_radiant_gcstats) { printf("SKIP: no radiant_gc_setmode / radiant_gcstats (not our dll)\n"); return 0; }
    if (p_radiant_gcstats()->version < 5 || !(p_radiant_gcstats()->flags & 2)) {
        printf("SKIP: stats version %u flags %u (no generational collector in this build)\n", p_radiant_gcstats()->version, p_radiant_gcstats()->flags);
        return 0;
    }
    char brk[16] = "";
    GetEnvironmentVariableA("RADIANT_LUA_GENBREAK", brk, sizeof(brk));

    // reference: the switch off all along
    p_radiant_gc_setmode(0);
    lua_State* R = make(7);
    call(R, "grow(70000)");
    for (int ph = 0; ph < 6; ph++) { for (int k = 0; k < kPhase[ph]; k++) tick(R, 1); if (ph == 4) fullgc(R); }
    fullgc(R); fullgc(R);
    const std::string ref = call(R, "return report()");
    const GcSlot* rs = slot(R);
    check(rs->genenter == 0 && rs->kn[1] == 0, "ref", "mode off: never in gen mode", rs);
    p_lua_close(R);

    // 1 load: the gate opened before this state was made
    p_radiant_gc_setmode(1);
    lua_State* L = make(7);
    call(L, "grow(70000)");
    auto S = [&]() { return slot(L); };                     // (a state's slot is claimed at its first pause)
    for (int k = 0; k < kPhase[0]; k++) tick(L, 1);
    check(S()->totalbytes >= 16u << 20 && S()->genenter == 0 && S()->kn[1] == 0, "1 load", "state made after setmode(1): stays incremental", S());
    // 2 play
    p_radiant_gc_setmode(1);
    for (int k = 0; k < kPhase[1]; k++) tick(L, 1);
    const unsigned long long y2 = S()->kn[1];
    check(S()->genenter == 1 && S()->genleave == 0 && y2 > 0, "2 play", "next setmode(1): in gen mode, young collections", S());
    // 3 off
    p_radiant_gc_setmode(0);
    for (int k = 0; k < 10; k++) tick(L, 1);
    const unsigned long long y3 = S()->kn[1], a3 = S()->kn[0];
    for (int k = 10; k < kPhase[2]; k++) tick(L, 1);
    check(S()->genleave == 1 && S()->kn[1] == y3 && S()->kn[0] > a3, "3 off", "setmode(0): left, no young collections, atomics again", S());
    // 4 on
    p_radiant_gc_setmode(1);
    for (int k = 0; k < kPhase[3]; k++) tick(L, 1);
    const unsigned long long y4 = S()->kn[1];
    check(S()->genenter == 2 && y4 > y3, "4 on", "setmode(1): in gen mode again", S());
    // 5 full GC in gen mode (the save)
    for (int k = 0; k < kPhase[4]; k++) tick(L, 1);
    fullgc(L);
    const unsigned long long y5 = S()->kn[1];
    for (int k = 0; k < kPhase[5] / 2; k++) tick(L, 1);
    check(S()->genleave == 1 && S()->kn[1] > y5, "5 save", "full GC in gen mode: gen mode afterwards", S());
    // 6 off again (the remaining rounds of phase 6 run with the switch off)
    p_radiant_gc_setmode(0);
    for (int k = kPhase[5] / 2; k < kPhase[5]; k++) tick(L, 1);
    check(S()->genleave == 2, "6 off", "setmode(0) again: left", S());
    fullgc(L); fullgc(L);
    const std::string got = call(L, "return report()");
    printf("%-7s reference: %s\n%-7s switched : %s\n", "result", ref.c_str(), "", got.c_str());
    check(got == ref && got.find("twice 0") != std::string::npos, "result", "same survivors and finalizers, each finalized once", S());
    p_lua_close(L);

    // 7 small state: the gate moves after it was made, but its heap stays < 16 MB
    lua_State* M = make(9);
    call(M, "grow(3000)");
    p_radiant_gc_setmode(1);
    for (int k = 0; k < 40; k++) { call(M, "churn(2000, 0.01)"); idle(M); }
    check(slot(M)->totalbytes < 16u << 20 && slot(M)->genenter == 0, "7 small", "heap < 16 MB: stays incremental", slot(M));
    p_radiant_gc_setmode(0);
    p_lua_close(M);

    printf("%s%s%s\n", fails ? "FAIL" : "PASS", brk[0] ? " (RADIANT_LUA_GENBREAK=" : "", brk[0] ? (std::string(brk) + ")").c_str() : "");
    return fails ? 1 : 0;
}
