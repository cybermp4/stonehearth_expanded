// lua_native_test.cpp - offline test of hook\src\lua_native.h (docs\lua_native_ports.md).
//   lua_native_test.exe hash <file> <first> <last>        span hash of lines first..last (as the hook computes it)
//   lua_native_test.exe scp <lua dll> <pathfinder_component.lua> [seeds] [steps]
//       Port P_SCP: the stock function text (lines 293-306 of the given file, at the same line numbers) is loaded through
//       the hook's lua_load path in four states: A stock (port off), B port on, C verify, D probe only. The same random
//       calls run in each (points with holes / a metatable / not a table, odd index and limit values, _sv with
//       __newindex, _sv or __saved_variables missing or not raw, mark_changed failing, table.insert replaced by a Lua
//       function, self nil). After every call: success, error text, returned value, the stored path (point identities),
//       __newindex log, mark_changed count. B and D must equal A exactly; C must equal A except the mark_changed count
//       and the __newindex log (verify runs both versions) and must count 0 mismatches.
//   lua_native_test.exe timers <lua dll> <time_tracker_controller.lua> <timer_controller.lua> [seeds] [steps]
//       ln_timers: the stock tracker and timer controller loaded through the hook in three states (off, on, on +
//       ln_probe), random timers (non-persistent / persistent / saved bindings / a C callback / nil, errors, timers made
//       and destroyed while firing): the printed lines must be equal and every callback call counted in a row.
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <cstdio>
#include <cstdint>
#include <cstdlib>
#include <string>
#include <vector>

static int g_logLines = 0;
static void logf(const char* fmt, ...) {
    if (g_logLines++ > 40) return;
    va_list ap; va_start(ap, fmt); vprintf(fmt, ap); va_end(ap); printf("\n");
}
static bool patch_iat(HMODULE, const char*, const char*, void*, void**) { return false; }
static FILE* open_run_file(const wchar_t*, const wchar_t*) { return nullptr; }
#include "../src/lua_native.h"

typedef lua_State* (*newstate_t)();
typedef void (*openlibs_t)(lua_State*);
typedef int (*loadstring_t)(lua_State*, const char*);
static newstate_t luaL_newstate_; static openlibs_t luaL_openlibs_; static loadstring_t luaL_loadstring_;
static void (*lua_close_)(lua_State*);
static void (*lua_setfield_)(lua_State*, int, const char*);

static std::string read_file(const char* p) {
    FILE* f = nullptr; fopen_s(&f, p, "rb");
    if (!f) { printf("cannot read %s\n", p); exit(2); }
    std::string s; char b[65536]; size_t n;
    while ((n = fread(b, 1, sizeof b, f)) > 0) s.append(b, n);
    fclose(f);
    return s;
}
// lines first..last of src (with their line ends), placed at the same line numbers; line 1 = header
static std::string extract(const std::string& src, int first, int last, const char* header, const char* footer) {
    std::string out = header; out += "\n";
    for (int i = 2; i < first; i++) out += "\n";
    size_t pos = 0; int line = 1;
    while (pos < src.size() && line < first) { if (src[pos] == '\n') line++; pos++; }
    while (pos < src.size() && line <= last) { out += src[pos]; if (src[pos] == '\n') line++; pos++; }
    if (out.back() != '\n') out += "\n";
    out += footer; out += "\n";
    return out;
}

struct BufRd { const std::string* s; bool done; };
static const char* buf_reader(lua_State*, void* ud, size_t* sz) {
    BufRd* b = (BufRd*)ud;
    if (b->done) { *sz = 0; return nullptr; }
    b->done = true;
    // deliver in two pieces (the engine's reader may too)
    *sz = b->s->size();
    return b->s->data();
}

static const char* kDriver = R"LUA(
local SEED, STEPS, LENIENT = SEED, STEPS, LENIENT
local s = SEED % 2147483647; if s <= 0 then s = s + 2147483646 end
local function rnd(n) s = (s * 16807) % 2147483647; return (s % n) + 1 end
local out = {}
local function W(x) out[#out + 1] = x end
local P = {}
for i = -2, 50 do P[i] = { id = i } end
local orig_insert = table.insert
local SVMT = { __index = { mark_changed = function(self) self.n = self.n + 1; if self.fail then error('mark_changed failed ' .. self.n) end end } }
local nilog = {}
for step = 1, STEPS do
   nilog = {}
   if rnd(400) == 1 then
      table.insert = function(t, v) nilog[#nilog + 1] = 'ti'; return orig_insert(t, v) end
   elseif rnd(200) == 1 then
      table.insert = orig_insert
   end
   local kind = rnd(24)
   local sv, svars = {}, setmetatable({ n = 0 }, SVMT)
   local self = setmetatable({ _sv = sv, __saved_variables = svars }, { __index = PFC })
   if kind == 1 then self._sv = nil
   elseif kind == 2 then setmetatable(sv, { __newindex = function(t, k, v) nilog[#nilog + 1] = 'ni ' .. tostring(k); rawset(t, k, v) end })
   elseif kind == 3 then self.__saved_variables = nil
   elseif kind == 4 then svars.fail = true
   elseif kind == 5 then self._sv = nil; getmetatable(self).__index = setmetatable({ _sv = sv }, { __index = PFC })
   elseif kind == 6 then self = nil
   elseif kind == 7 then self._sv = 5
   elseif kind == 8 then self.__saved_variables = setmetatable({ n = 0 }, { __index = {} })   -- no mark_changed
   elseif kind == 9 then sv.current_path = 'old'
   end
   -- points
   local points
   local pk = rnd(12)
   if pk == 1 then points = nil elseif pk == 2 then points = false
   elseif pk == 3 then points = 'str'
   else
      points = {}
      local n = rnd(45) - 1
      for i = 1, n do if rnd(9) ~= 1 then points[i] = P[rnd(50)] end end
      if rnd(10) == 1 then points[0] = P[0]; points[-1] = P[-1] end
      if pk == 4 then setmetatable(points, { __index = function(t, k) nilog[#nilog + 1] = 'pi ' .. tostring(k); return P[-2] end }) end
      if pk == 5 then setmetatable(points, {}) end
   end
   local function num()
      local k = rnd(16)
      if k == 1 then return nil elseif k == 2 then return 1.5 elseif k == 3 then return '3'
      elseif k == 4 then return 0/0 elseif k == 5 then return -2 elseif k == 6 then return 0
      elseif k == 7 then return 7.9 end
      return rnd(48) - 1
   end
   local index, stop = num(), num()
   local ok, r = pcall(PFC.set_current_path, self, points, index, stop)
   local cp = sv.current_path
   local d
   if type(cp) == 'table' then
      local ids = {}
      for i = 1, #cp + 1 do ids[#ids + 1] = cp[i] and tostring(cp[i].id) or 'n' end
      local cnt = 0
      for _ in pairs(cp) do cnt = cnt + 1 end
      d = 'T' .. table.concat(ids, ',') .. '#' .. cnt .. (getmetatable(cp) and 'M' or '')
   else d = tostring(cp) end
   local mc = type(self) == 'table' and type(rawget(self, '__saved_variables')) == 'table' and rawget(self, '__saved_variables').n or -1
   if LENIENT then mc = mc > 0 and 'y' or tostring(mc) end
   W(step .. ' ' .. kind .. '/' .. pk .. ' ' .. tostring(ok) .. ' ' .. (ok and tostring(r == self) or tostring(r)) .. ' ' .. d .. ' mc=' .. tostring(mc)
     .. ' log=' .. (LENIENT and '' or table.concat(nilog, ';')) .. (LENIENT and ('ti=' .. tostring(#nilog > 0)) or ''))
end
table.insert = orig_insert
return table.concat(out, '\n')
)LUA";

static std::string run_world(const std::string& chunk, int mode, int probe, int seed, int steps, bool lenient) {
    lnat::g_mode[lnat::P_SCP] = mode;
    lnat::g_probe = probe;
    lua_State* L = luaL_newstate_();
    luaL_openlibs_(L);
    lnat::A.createtable(L, 0, 0); lnat::A.createtable(L, 0, 0); lua_setfield_(L, -2, "sim"); lua_setfield_(L, lnat::GLOBALS, "_radiant");
    BufRd rd{ &chunk, false };
    if (lnat::hk_load(L, buf_reader, &rd, "@stonehearth/components/pathfinder/pathfinder_component.lua") != 0) {
        printf("load error: %s\n", lnat::A.tolstring(L, -1, nullptr)); exit(1);
    }
    if (lnat::A.pcall(L, 0, 1, 0) != 0) { printf("chunk error: %s\n", lnat::A.tolstring(L, -1, nullptr)); exit(1); }
    lua_setfield_(L, lnat::GLOBALS, "PFC");
    lnat::A.pushnumber(L, seed); lua_setfield_(L, lnat::GLOBALS, "SEED");
    lnat::A.pushnumber(L, steps); lua_setfield_(L, lnat::GLOBALS, "STEPS");
    lnat::A.pushnumber(L, lenient ? 1 : 0); lua_setfield_(L, lnat::GLOBALS, "LENIENT");
    if (!lenient) { lnat::A.pushnil(L); lua_setfield_(L, lnat::GLOBALS, "LENIENT"); }
    if (luaL_loadstring_(L, kDriver) != 0 || lnat::A.pcall(L, 0, 1, 0) != 0) { printf("driver error: %s\n", lnat::A.tolstring(L, -1, nullptr)); exit(1); }
    size_t n = 0; const char* s = lnat::A.tolstring(L, -1, &n);
    std::string r(s, n);
    lua_close_(L);
    return r;
}

// ---- ln_timers: the stock time tracker + timer controller, random timers --------------------------------------------
static const char* kTimerPrelude = R"LUA(
local out = {}
OUT = out
local function W(x) out[#out + 1] = x end
local NPTMT = { __index = {
   is_active = function(self) return self.active end,
   get_expire_time = function(self) return self.expire end,
   get_reason = function(self) return '' end,
   destroy = function(self) self.active = false end,
   fire = function(self, now)
      if self.rep then self.expire = now + self.dur else self.active = false end
      local r = { self.fn(now) }
      W('ret ' .. #r)
   end } }
_radiant.sim.NonPersistentTimer = function(fn, now, duration, repeating)
   return setmetatable({ fn = fn, expire = now + duration, dur = duration, rep = repeating, active = true }, NPTMT)
end
radiant = {
   class = function() return {} end,
   util = { get_global_config = function(k, d) return d end },
   log = { create_logger = function() return { error = function(self, ...) W('logerr ' .. string.format(...)) end } end, write = function() end },
   check_binding_load = function() return true end,
   xpcall = function(fn) return xpcall(fn, function(e) W('err ' .. (type(e) == 'string' and e or type(e))); return e end) end,
   invoke = function(b) CALLS = CALLS + 1; W('inv ' .. b.id) end,
}
class = radiant.class
CALLS, NPMADE = 0, 0
)LUA";

static const char* kTimerDriver = R"LUA(
local SEED, STEPS = SEED, STEPS
local s = SEED % 2147483647; if s <= 0 then s = s + 2147483646 end
local function rnd(n) s = (s * 16807) % 2147483647; return (s % n) + 1 end
local out = OUT
local function W(x) out[#out + 1] = x end
radiant.create_controller = function(name, ...)
   local c = setmetatable({ _sv = {}, __saved_variables = { mark_changed = function() W('mc') end } }, { __index = TC })
   c:create(...)
   return c
end
local tracker = setmetatable({ _sv = {} }, { __index = TT })
tracker:initialize()
tracker:create('test', 10)
local timers = {}
local cbs
local function add(reason, dur, fn, rep, persistent)
   if not persistent and type(fn) == 'function' then NPMADE = NPMADE + 1 end
   local t = tracker:set_timer(reason, dur, fn, rep, persistent)
   timers[#timers + 1] = t
   return t
end
cbs = {
   function(...) CALLS = CALLS + 1; W('a ' .. select('#', ...) .. ' ' .. tostring((...)) .. ' ' .. tracker:get_now()) end,
   function() CALLS = CALLS + 1; W('b'); error('boom ' .. tracker:get_now()) end,
   function() CALLS = CALLS + 1; W('c'); if rnd(3) == 1 then add('inner', rnd(30) - 1, cbs[1], rnd(2) == 1, false) end end,
   function() CALLS = CALLS + 1; local t = timers[rnd(#timers + 1)]; W('d ' .. tostring(t ~= nil)); if t then t:destroy() end end,
   function() CALLS = CALLS + 1; W('e'); return 1, nil, 3 end,
   function() CALLS = CALLS + 1; W('f'); error({ code = 7 }) end,
   string.len,                                -- a C callback: not counted in CALLS (the [C] row is)
}
for step = 1, STEPS do
   local k = rnd(10)
   if k <= 4 then
      local cb = cbs[rnd(#cbs)]
      local persistent = rnd(4) == 1
      local fn = cb
      if persistent and rnd(3) == 1 then fn = { id = step } end   -- a saved binding (radiant.invoke)
      if not persistent and rnd(60) == 1 then fn = nil end
      add('r' .. rnd(5), rnd(40) - 1, fn, rnd(3) == 1, persistent)
   elseif k == 5 then
      local t = timers[rnd(#timers + 1)]
      if t then t:destroy() end
   else
      tracker:increment_now(rnd(15) - 1)
   end
   W('s ' .. step .. ' ' .. tracker:get_now() .. ' ' .. #timers)
end
return table.concat(out, '\n')
)LUA";

struct TimerWorld { std::string out; int64_t calls, npMade, rowFires, wrapped, cFires; int rows; };
static TimerWorld run_timer_world(const std::string& tt, const std::string& tc, int timers, int probe, int seed, int steps) {
    lnat::g_timers = timers;
    lnat::g_probe = probe;
    memset(lnat::g_tr, 0, sizeof(lnat::g_tr)); memset(lnat::g_trIdx, 0, sizeof(lnat::g_trIdx));
    lnat::g_nTr = 0; lnat::g_trWrapped = lnat::g_trBound = 0;
    lua_State* L = luaL_newstate_();
    luaL_openlibs_(L);
    lnat::A.createtable(L, 0, 0); lnat::A.createtable(L, 0, 0); lua_setfield_(L, -2, "sim"); lua_setfield_(L, lnat::GLOBALS, "_radiant");
    if (luaL_loadstring_(L, kTimerPrelude) != 0 || lnat::A.pcall(L, 0, 0, 0) != 0) { printf("prelude error: %s\n", lnat::A.tolstring(L, -1, nullptr)); exit(1); }
    const std::string* srcs[2] = { &tt, &tc };
    const char* names[2] = { "@radiant/controllers/time_tracker_controller.lua", "@radiant/controllers/timer_controller.lua" };
    const char* globals[2] = { "TT", "TC" };
    for (int i = 0; i < 2; i++) {
        BufRd rd{ srcs[i], false };
        if (lnat::hk_load(L, buf_reader, &rd, names[i]) != 0) { printf("load error: %s\n", lnat::A.tolstring(L, -1, nullptr)); exit(1); }
        if (lnat::A.pcall(L, 0, 1, 0) != 0) { printf("chunk error: %s\n", lnat::A.tolstring(L, -1, nullptr)); exit(1); }
        lua_setfield_(L, lnat::GLOBALS, globals[i]);
    }
    lnat::A.pushnumber(L, seed); lua_setfield_(L, lnat::GLOBALS, "SEED");
    lnat::A.pushnumber(L, steps); lua_setfield_(L, lnat::GLOBALS, "STEPS");
    if (luaL_loadstring_(L, kTimerDriver) != 0 || lnat::A.pcall(L, 0, 1, 0) != 0) { printf("driver error: %s\n", lnat::A.tolstring(L, -1, nullptr)); exit(1); }
    TimerWorld w{};
    size_t n = 0; const char* s = lnat::A.tolstring(L, -1, &n);
    w.out.assign(s, n);
    lnat::A.getfield(L, lnat::GLOBALS, "CALLS"); w.calls = (int64_t)lnat::A.tonumber(L, -1);
    lnat::A.getfield(L, lnat::GLOBALS, "NPMADE"); w.npMade = (int64_t)lnat::A.tonumber(L, -1);
    for (int i = 0; i < lnat::kMaxTimerRows; i++) {
        w.rowFires += lnat::g_tr[i].fires;
        if (!strncmp(lnat::g_tr[i].name, "[C]", 3)) w.cFires += lnat::g_tr[i].fires;
    }
    w.wrapped = lnat::g_trWrapped;
    w.rows = lnat::g_nTr;
    lua_close_(L);
    return w;
}

static int first_diff_line(const std::string& a, const std::string& b, std::string& la, std::string& lb) {
    size_t i = 0, j = 0; int line = 1;
    while (i < a.size() || j < b.size()) {
        size_t ea = a.find('\n', i), eb = b.find('\n', j);
        std::string x = a.substr(i, ea == std::string::npos ? std::string::npos : ea - i), y = b.substr(j, eb == std::string::npos ? std::string::npos : eb - j);
        if (x != y) { la = x; lb = y; return line; }
        if (ea == std::string::npos || eb == std::string::npos) break;
        i = ea + 1; j = eb + 1; line++;
    }
    return 0;
}

int main(int argc, char** argv) {
    if (argc >= 5 && !strcmp(argv[1], "hash")) {
        std::string s = read_file(argv[2]);
        printf("%016llx\n", (unsigned long long)lnat::span_hash(s.data(), s.size(), atoi(argv[3]), atoi(argv[4])));
        return 0;
    }
    const bool timersMode = argc >= 5 && !strcmp(argv[1], "timers");
    if (!timersMode && (argc < 4 || strcmp(argv[1], "scp"))) { printf("usage: see the header\n"); return 2; }
    HMODULE lua = LoadLibraryA(argv[2]);
    if (!lua || !lnat::A.get(lua)) { printf("cannot load %s\n", argv[2]); return 2; }
    *(FARPROC*)&luaL_newstate_ = GetProcAddress(lua, "luaL_newstate"); *(FARPROC*)&luaL_openlibs_ = GetProcAddress(lua, "luaL_openlibs");
    *(FARPROC*)&luaL_loadstring_ = GetProcAddress(lua, "luaL_loadstring"); *(FARPROC*)&lua_close_ = GetProcAddress(lua, "lua_close");
    *(FARPROC*)&lua_setfield_ = GetProcAddress(lua, "lua_setfield");
    lnat::g_loadOrig = lnat::A.load;
    LARGE_INTEGER fq; QueryPerformanceFrequency(&fq); lnat::g_tickMs = 1000.0 / (double)fq.QuadPart;
    if (timersMode) {
        // A: ln_timers off; B: on; C: on + ln_probe (set_timer wrapped twice). B and C must print exactly what A
        // prints; in B and C every callback call must be counted in a row (CALLS + the C callback's row) and every
        // non-persistent function callback wrapped once.
        const std::string tt = read_file(argv[3]), tc = read_file(argv[4]);
        const int seeds = argc > 5 ? atoi(argv[5]) : 100, steps = argc > 6 ? atoi(argv[6]) : 3000;
        int fails = 0; int64_t fires = 0, wrapped = 0; int rows = 0;
        for (int seed = 1; seed <= seeds; seed++) {
            const TimerWorld a = run_timer_world(tt, tc, 0, 0, seed, steps);
            const TimerWorld b = run_timer_world(tt, tc, 1, 0, seed, steps);
            const TimerWorld c = run_timer_world(tt, tc, 1, 1, seed, steps);
            std::string x, y; int ln;
            if ((ln = first_diff_line(a.out, b.out, x, y))) { fails++; if (fails < 5) printf("seed %d timers on differs at line %d:\n  off %s\n  on  %s\n", seed, ln, x.c_str(), y.c_str()); }
            if ((ln = first_diff_line(a.out, c.out, x, y))) { fails++; if (fails < 5) printf("seed %d timers + probe differs at line %d:\n  off %s\n  on  %s\n", seed, ln, x.c_str(), y.c_str()); }
            if (a.rowFires != 0) { fails++; printf("seed %d: off world counted %lld fires\n", seed, (long long)a.rowFires); }
            for (const TimerWorld* w : { &b, &c }) {
                if (w->rowFires != w->calls + w->cFires) { fails++; if (fails < 8) printf("seed %d: rows count %lld fires, callbacks ran %lld (+ %lld C)\n", seed, (long long)w->rowFires, (long long)w->calls, (long long)w->cFires); }
                if (w->wrapped != w->npMade) { fails++; if (fails < 8) printf("seed %d: %lld callbacks wrapped, %lld non-persistent function timers made\n", seed, (long long)w->wrapped, (long long)w->npMade); }
            }
            fires += b.rowFires; wrapped += b.wrapped; rows = b.rows;
        }
        printf("timers: %lld fires counted, %lld callbacks wrapped, %d rows in the last world (C callback included)\n",
               (long long)fires, (long long)wrapped, rows);
        for (int i = 0; i < lnat::g_nTr && i < 12; i++)
            printf("  row %-48s reason %-8s np %lld p %lld fires %lld\n", lnat::g_tr[i].name, lnat::g_tr[i].reason,
                   (long long)lnat::g_tr[i].npMade, (long long)lnat::g_tr[i].pMade, (long long)lnat::g_tr[i].fires);
        printf("%s: %d seeds x %d steps, %d differences\n", fails ? "FAIL" : "PASS", seeds, steps, fails);
        return fails ? 1 : 0;
    }
    const std::string src = read_file(argv[3]);
    const uint64_t h = lnat::span_hash(src.data(), src.size(), 293, 306);
    printf("span hash 293-306: %016llx (header constant %016llx)\n", (unsigned long long)h, (unsigned long long)lnat::kScpHash);
    if (h != lnat::kScpHash) { printf("FAIL: the file's text is not the one the port was written from\n"); return 1; }
    const std::string chunk = extract(src, 293, 306, "local PathFinderComponent = {}", "return PathFinderComponent");
    const int seeds = argc > 4 ? atoi(argv[4]) : 100, steps = argc > 5 ? atoi(argv[5]) : 3000;
    int fails = 0;
    for (int seed = 1; seed <= seeds; seed++) {
        const lnat::PortStat before = lnat::g_ps[lnat::P_SCP];
        const std::string a = run_world(chunk, 0, 0, seed, steps, false);
        const std::string b = run_world(chunk, 1, 0, seed, steps, false);
        const std::string d = run_world(chunk, 0, 1, seed, steps, false);
        const std::string al = run_world(chunk, 0, 0, seed, steps, true);
        const lnat::PortStat mid = lnat::g_ps[lnat::P_SCP];
        const std::string c = run_world(chunk, 2, 0, seed, steps, true);
        const lnat::PortStat after = lnat::g_ps[lnat::P_SCP];
        std::string x, y; int ln;
        if ((ln = first_diff_line(a, b, x, y))) { fails++; if (fails < 5) printf("seed %d port differs at line %d:\n  stock %s\n  port  %s\n", seed, ln, x.c_str(), y.c_str()); }
        if ((ln = first_diff_line(a, d, x, y))) { fails++; if (fails < 5) printf("seed %d probe differs at line %d:\n  stock %s\n  probe %s\n", seed, ln, x.c_str(), y.c_str()); }
        if ((ln = first_diff_line(al, c, x, y))) { fails++; if (fails < 5) printf("seed %d verify differs at line %d:\n  stock  %s\n  verify %s\n", seed, ln, x.c_str(), y.c_str()); }
        if (after.mismatch != mid.mismatch) { fails++; printf("seed %d: verify counted %lld mismatches\n", seed, (long long)(after.mismatch - mid.mismatch)); }
        if (seed == seeds) {
            printf("port: %lld calls, %lld native, %lld fallback (all seeds so far); verify %lld compared\n", (long long)mid.calls,
                   (long long)mid.fast, (long long)mid.fallback, (long long)after.verified);
            (void)before;
        }
    }
    const int np = lnat::g_nPr;
    for (int i = 0; i < np; i++) printf("probe %s: %lld calls, %lld errors\n", lnat::g_pr[i].name, (long long)lnat::g_pr[i].calls, (long long)lnat::g_pr[i].errors);
    printf("%s: %d seeds x %d steps, %d differences\n", fails ? "FAIL" : "PASS", seeds, steps, fails);
    return fails ? 1 : 0;
}
