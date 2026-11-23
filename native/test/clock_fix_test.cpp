// Offline test for clock_wrap_fix (native\hook\clock_fix.h): fakes clocks a minute before a 32-bit wrap.
//   clock_fix_test.exe <lua-5.1.5.dll> <stock radiant/controllers/time_tracker_controller.lua (extracted from radiant.smod)>
// [ext]      ClkExt: 64-bit extension of a 32-bit counter across its wrap, continuity of the first value.
// [qpc]      the engine-exact QPC -> ms / us conversions and the continuity offset: equal to the engine's truncated
//            values before a 2^32 boundary, still counting up after it.
// [lua]      the STOCK Lua real-time tracker + a copy of radiant.tick_realtime, fed by the original _host:get_realtime
//            ((uint32 ms) / 1000) and by the fixed one, 60 s before a wrap: an AI-style 250 ms backoff chain and a 1 s
//            interval, counted before and after the wrap.
// [native]   a model of the native real-time tracker (time_tracker.cpp 0x793F70: uint32 now, fire when !(now < expire))
//            with a LuaThread::sleep_realtime(250) loop, fed raw timeGetTime and clk_tracker_now.
// Exit code 0 = every check passed.
#include <windows.h>
#include <cstdio>
#include <cstdint>
#include <cmath>
#include <string>
#include <vector>
#include "../hook/clock_fix.h"

static int g_fail = 0;
#define CHECK(c, ...) do { if (!(c)) { g_fail++; printf("  FAIL: "); printf(__VA_ARGS__); printf("\n"); } } while (0)

// ---------------------------------------------------------------------------------------------------------------------
static void test_ext() {
    printf("[ext]\n");
    uint32_t seed = 12345; auto rnd = [&]() { seed = seed * 1103515245u + 12345u; return (seed >> 8) & 0xFFFF; };
    ClkExt s; uint32_t raw = 0xFFFFF000u; uint64_t sum = 0;
    const uint64_t first = clk_extend(s, raw);
    CHECK(first == raw, "first value %llu != raw %u", (unsigned long long)first, raw);
    uint64_t prev = first; int wraps = 0, backSteps = 0;
    for (int i = 0; i < 200000; i++) {
        const uint32_t step = 1 + rnd() % 100;
        const uint32_t before = raw; raw += step; sum += step; if (raw < before) wraps++;
        const uint64_t v = clk_extend(s, raw);
        if (v <= prev) backSteps++;
        prev = v;
    }
    CHECK(wraps == 1, "expected one raw wrap, got %d", wraps);
    CHECK(prev - first == sum, "extended span %llu != true span %llu", (unsigned long long)(prev - first), (unsigned long long)sum);
    CHECK(backSteps == 0, "%d steps went back", backSteps);
    const uint64_t v1 = clk_extend(s, raw - 7);            // a small step back maps back exactly
    CHECK(v1 == prev - 7, "step back: %llu != %llu", (unsigned long long)v1, (unsigned long long)(prev - 7));
    printf("  200000 random steps across the wrap: span %llu ms exact, monotonic, first value = raw\n", (unsigned long long)sum);
}

// ---------------------------------------------------------------------------------------------------------------------
static uint32_t eng_ms32(int64_t q, int64_t f) { return (uint32_t)(uint64_t)ceil((double)((q * 1000) / f)); }       // 0x7A5B00
static uint32_t eng_us32(int64_t q, int64_t f) { return (uint32_t)(int64_t)ceil((double)q * 1000000.0 / (double)f); } // get_realtime_us
static void test_qpc() {
    printf("[qpc]\n");
    const int64_t freqs[] = { 10000000, 3579545, 2441406, 1000000000 };
    for (int64_t f : freqs) {
        for (int kind = 0; kind < 2; kind++) {
            // start 60 s (ms) / 60 ms (us) before the 2nd 2^32 boundary of the unit, walk 120 s / 120 ms in 1/1000 steps
            const double unitPerSec = kind ? 1e6 : 1e3;
            const double startUnits = 2.0 * 4294967296.0 - 60.0 * unitPerSec / (kind ? 1000.0 : 1.0);
            int64_t q = (int64_t)(startUnits / unitPerSec * (double)f);
            const int64_t qStep = (int64_t)((kind ? 0.00012 : 0.12) * (double)f);   // 120 ms / 120 us
            uint64_t k0 = 0; bool have = false; uint64_t prev = 0; int mism = 0, crossed = 0, back = 0;
            for (int i = 0; i < 1000; i++, q += qStep) {
                const uint64_t full = kind ? clk_qpc_to_us(q, f) : clk_qpc_to_ms(q, f);
                const uint32_t eng = kind ? eng_us32(q, f) : eng_ms32(q, f);
                if ((uint32_t)full != eng) mism++;
                if (!have) { k0 = clk_k0(full); have = true; }
                const uint64_t ext = full - k0;
                if (ext < 4294967296ull && (uint32_t)ext != eng) mism++;   // before the boundary: identical to the engine
                if (ext >= 4294967296ull) crossed++;
                if (i && ext < prev) back++;
                prev = ext;
            }
            CHECK(mism == 0, "freq %lld %s: %d values differ from the engine's", (long long)f, kind ? "us" : "ms", mism);
            CHECK(crossed > 0 && back == 0, "freq %lld %s: crossed %d, steps back %d", (long long)f, kind ? "us" : "ms", crossed, back);
        }
    }
    printf("  4 QPC frequencies x ms/us: equal to the engine's 32-bit values before the boundary, counting on after it\n");
}

// ---------------------------------------------------------------------------------------------------------------------
struct lua_State;
typedef int (*lua_CFunction)(lua_State*);
#define LUA_GLOBALSINDEX (-10002)
#define API(ret, name, args) typedef ret (*name##_t) args; static name##_t p_##name;
API(lua_State*, luaL_newstate, (void))
API(void, luaL_openlibs, (lua_State*))
API(int, luaL_loadbuffer, (lua_State*, const char*, size_t, const char*))
API(int, lua_pcall, (lua_State*, int, int, int))
API(const char*, lua_tolstring, (lua_State*, int, size_t*))
API(void, lua_settop, (lua_State*, int))
API(void, lua_close, (lua_State*))
API(void, lua_pushcclosure, (lua_State*, lua_CFunction, int))
API(void, lua_setfield, (lua_State*, int, const char*))
API(void, lua_getfield, (lua_State*, int, const char*))
API(void, lua_pushnumber, (lua_State*, double))
API(double, lua_tonumber, (lua_State*, int))
API(void, lua_pushstring, (lua_State*, const char*))
static HMODULE g_dll;
template <class T> static bool res(T& p, const char* n) { p = (T)GetProcAddress(g_dll, n); if (!p) printf("MISSING EXPORT %s\n", n); return p != nullptr; }
#define R(name) ok &= res(p_##name, #name);

static int g_model;                                         // 0 = original _host:get_realtime, 1 = clock_wrap_fix
static int64_t g_q, g_f = 10000000;                         // fake QPC
static bool g_k0Set; static uint64_t g_k0;
static int l_get_realtime(lua_State* L) {
    const uint64_t full = clk_qpc_to_ms(g_q, g_f);
    double v;
    if (g_model == 0) v = (double)(uint32_t)full / 1000.0;  // ScriptHost::get_realtime: (uint32 ms) / 1000
    else {                                                   // hk_get_realtime: full - k0 fixed at the first call
        if (!g_k0Set) { g_k0 = clk_k0(full); g_k0Set = true; }
        v = (double)(full - g_k0) / 1000.0;
    }
    p_lua_pushnumber(L, v);
    return 1;
}
static const char* kHarness = R"LUA(
function class()
   local c = {}
   c.__index = c
   return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end })
end
local NPT = class()                                          -- stand-in for the engine's NonPersistentTimer
function NPT:__init(fn, now, duration, repeating) self._fn, self._dur, self._rep, self._expire, self._active = fn, duration, repeating, now + duration, true end
function NPT:is_active() return self._active end
function NPT:get_expire_time() return self._expire end
function NPT:get_reason() return 'test' end
function NPT:fire(now) if self._rep then self._expire = now + self._dur else self._active = false end; self._fn() end
_radiant = { sim = { NonPersistentTimer = NPT } }
radiant = { util = { get_global_config = function(_, d) return d end },
            xpcall = function(f) local ok, e = pcall(f); if not ok then error(e) end end, inc2d = function() end }
local TimeTracker = assert(loadfile(TRACKER_PATH))()
local tt = setmetatable({ _sv = {} }, TimeTracker)
tt:initialize(); tt:create('realtime', 0.05)                 -- radiant/server.lua: the realtime tracker, 50 ms epochs
local last_system_time = nil                                 -- radiant.tick_realtime (radiant/modules/timer.lua), log line left out
local function tick_realtime()
   local system_time = host_get_realtime()
   if last_system_time == nil then last_system_time = system_time end
   local delta = system_time - last_system_time
   tt:increment_now(delta)
   last_system_time = system_time
end
fires_chain, fires_interval = 0, 0
local function chain() fires_chain = fires_chain + 1; tt:set_timer('chain', 0.25, chain, false, false) end   -- radiant.set_realtime_timer(250)
tt:set_timer('chain', 0.25, chain, false, false)
tt:set_timer('interval', 1.0, function() fires_interval = fires_interval + 1 end, true, false)                -- set_realtime_interval(1000)
function frame() tick_realtime(); return tt:get_now() end
)LUA";

static bool run_lua_model(const char* trackerPath, int model, int out[4], double* nowJump) {
    g_model = model; g_k0Set = false;
    const uint64_t startMs = 2ull * 4294967296ull - 60000;  // 60 s before the PC's 2nd 49.7-day boundary (99.4 days uptime)
    g_q = (int64_t)(startMs * (uint64_t)(g_f / 1000));
    lua_State* L = p_luaL_newstate(); p_luaL_openlibs(L);
    p_lua_pushcclosure(L, l_get_realtime, 0); p_lua_setfield(L, LUA_GLOBALSINDEX, "host_get_realtime");
    p_lua_pushstring(L, trackerPath); p_lua_setfield(L, LUA_GLOBALSINDEX, "TRACKER_PATH");
    if (p_luaL_loadbuffer(L, kHarness, strlen(kHarness), "harness") || p_lua_pcall(L, 0, 0, 0)) {
        printf("  harness error: %s\n", p_lua_tolstring(L, -1, nullptr)); p_lua_close(L); return false;
    }
    const int frames = 12000, wrapFrame = 1200;              // 50 ms frames: 10 min, the wrap after 60 s
    int chainAt = 0, intAt = 0; double prevNow = 0, minJump = 0;
    for (int i = 0; i < frames; i++) {
        if (i == wrapFrame) {
            p_lua_getfield(L, LUA_GLOBALSINDEX, "fires_chain"); chainAt = (int)p_lua_tonumber(L, -1);
            p_lua_getfield(L, LUA_GLOBALSINDEX, "fires_interval"); intAt = (int)p_lua_tonumber(L, -1); p_lua_settop(L, 0);
        }
        p_lua_getfield(L, LUA_GLOBALSINDEX, "frame");
        if (p_lua_pcall(L, 0, 1, 0)) { printf("  frame error: %s\n", p_lua_tolstring(L, -1, nullptr)); p_lua_close(L); return false; }
        const double now = p_lua_tonumber(L, -1); p_lua_settop(L, 0);
        if (i && now - prevNow < minJump) minJump = now - prevNow;
        prevNow = now;
        g_q += g_f / 20;                                     // +50 ms
    }
    p_lua_getfield(L, LUA_GLOBALSINDEX, "fires_chain"); const int chainEnd = (int)p_lua_tonumber(L, -1);
    p_lua_getfield(L, LUA_GLOBALSINDEX, "fires_interval"); const int intEnd = (int)p_lua_tonumber(L, -1);
    p_lua_close(L);
    out[0] = chainAt; out[1] = chainEnd - chainAt; out[2] = intAt; out[3] = intEnd - intAt; *nowJump = minJump;
    return true;
}
static void test_lua(const wchar_t* dll, const char* trackerPath) {
    printf("[lua]\n");
    g_dll = LoadLibraryW(dll);
    if (!g_dll) { g_fail++; printf("  FAIL: cannot load %ls (%lu)\n", dll, GetLastError()); return; }
    bool ok = true;
    R(luaL_newstate) R(luaL_openlibs) R(luaL_loadbuffer) R(lua_pcall) R(lua_tolstring) R(lua_settop) R(lua_close)
    R(lua_pushcclosure) R(lua_setfield) R(lua_getfield) R(lua_pushnumber) R(lua_tonumber) R(lua_pushstring)
    if (!ok) { g_fail++; return; }
    int o[2][4]; double jump[2];
    for (int m = 0; m < 2; m++) if (!run_lua_model(trackerPath, m, o[m], &jump[m])) { g_fail++; return; }
    for (int m = 0; m < 2; m++)
        printf("  %-9s 250 ms chain fired %4d before the wrap, %5d after (9 min); 1 s interval %3d / %4d; largest step of tracker now %.3f s\n",
               m ? "fixed:" : "original:", o[m][0], o[m][1], o[m][2], o[m][3], jump[m]);
    CHECK(o[0][1] == 0 && o[0][3] == 0 && jump[0] < -4294000.0, "original: expected the stall (after-wrap fires 0, now jumps back 49.7 days)");
    CHECK(o[1][1] > 1600 && o[1][3] > 480 && jump[1] >= 0.0, "fixed: expected timers to keep firing and now to stay monotonic");
}

// ---------------------------------------------------------------------------------------------------------------------
// time_tracker.cpp semantics: uint32 now; LuaThread::sleep_realtime -> 0x794600 sets expire = now + duration; each loop
// iteration 0x793F70 fires every timer with !(now < expire). kThreads AI threads sleep again after every wake-up (200-300
// ms, around ai_component.lua:542's 250), frames are 40-70 ms. A thread whose expire lands between the last update before
// timeGetTime's wrap and 2^32 never wakes again (for 49.7 days); one whose expire overflows past 2^32 wakes early, recovers.
static const int kThreads = 64;
// one run: returns the number of threads that never woke during the 2 minutes after the wrap
static int native_run(int model, bool alreadyRunning, uint32_t seed) {
    auto rnd = [&]() { seed = seed * 1103515245u + 12345u; return (seed >> 8) & 0xFFFF; };
    uint32_t now = 0, expire[kThreads]; int woke[kThreads] = {};
    ClkDomain dom; const uint64_t ptr = 0x1690;
    uint32_t raw = 0xFFFFFFFFu - 60000u + 1u + rnd() % 1000;   // ~60 s before timeGetTime's wrap
    if (alreadyRunning) now = raw - 50;                      // the tracker ran on raw timeGetTime before the fix was installed
    for (int i = 0; i < kThreads; i++) expire[i] = now + 200 + rnd() % 101;
    bool wrapped = false; uint32_t afterMs = 0;
    while (afterMs < 120000) {
        const uint32_t step = 40 + rnd() % 31;
        const uint32_t prev = raw; raw += step;
        if (raw < prev) wrapped = true;
        if (wrapped) afterMs += step;
        bool sight;
        now = model == 0 ? raw : clk_tracker_now(dom, ptr, now, raw, &sight);   // the tracker update with that value
        for (int i = 0; i < kThreads; i++)
            if (!(now < expire[i])) { if (wrapped) woke[i]++; expire[i] = now + 200 + rnd() % 101; }
    }
    int stalled = 0;
    for (int i = 0; i < kThreads; i++) if (woke[i] == 0) stalled++;
    return stalled;
}
static void test_native() {
    printf("[native]\n");
    const int kRuns = 200;
    int runsStalled[3] = {}, threadsStalled[3] = {};
    for (int r = 0; r < kRuns; r++)
        for (int m = 0; m < 3; m++) {
            const int s = native_run(m == 0 ? 0 : 1, m == 2, 1000u + 7919u * (uint32_t)r);
            if (s) runsStalled[m]++;
            threadsStalled[m] += s;
        }
    printf("  %d runs x %d sleep_realtime(250) threads, 40-70 ms frames, 2 min after timeGetTime's wrap:\n", kRuns, kThreads);
    printf("  original:                runs with stalled threads %3d, stalled threads %5d (%.1f %%)\n", runsStalled[0], threadsStalled[0],
           100.0 * threadsStalled[0] / (kRuns * kThreads));
    printf("  fixed, fresh tracker:    runs with stalled threads %3d, stalled threads %5d\n", runsStalled[1], threadsStalled[1]);
    printf("  fixed, tracker already running when installed (raw domain kept, not covered): %3d runs, %5d threads\n",
           runsStalled[2], threadsStalled[2]);
    CHECK(runsStalled[0] > 0, "original: expected stalled threads in some runs");
    CHECK(runsStalled[1] == 0, "fixed: expected no stalled thread");
    CHECK(runsStalled[2] > 0, "already-running tracker keeps the raw domain, so it should stall like the original");
    ClkDomain d; bool s1, s2, s3;                            // domain bookkeeping
    const uint32_t v1 = clk_tracker_now(d, 0xA, 0, 1000, &s1);
    const uint32_t v2 = clk_tracker_now(d, 0xA, v1, 1050, &s2);
    const uint32_t v3 = clk_tracker_now(d, 0xB, 0, 9000, &s3);   // a new Simulation: fresh domain again
    CHECK(s1 && v1 == kClkTrackerStart && !s2 && v2 == kClkTrackerStart + 50 && s3 && v3 == kClkTrackerStart,
          "domain bookkeeping: %u %u %u", v1, v2, v3);
}

int wmain(int argc, wchar_t** argv) {
    if (argc < 3) { printf("usage: clock_fix_test <lua dll> <time_tracker_controller.lua>\n"); return 2; }
    char path[MAX_PATH]; WideCharToMultiByte(CP_UTF8, 0, argv[2], -1, path, MAX_PATH, nullptr, nullptr);
    test_ext(); test_qpc(); test_lua(argv[1], path); test_native();
    printf(g_fail ? "FAILED: %d check(s)\n" : "ALL PASSED\n", g_fail);
    return g_fail ? 1 : 0;
}
