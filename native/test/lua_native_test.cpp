// lua_native_test.cpp - offline test of native\hook\lua_native.h (docs\lua_native_ports.md).
//   lua_native_test.exe hash <file> <first> <last>        span hash of lines first..last (as the hook computes it)
//   lua_native_test.exe scp <lua dll> <pathfinder_component.lua> [seeds] [steps]
//       Port P_SCP: the stock function text (lines 293-306 of the given file, at the same line numbers) is loaded through
//       the hook's lua_load path in four states: A stock (port off), B port on, C verify, D probe only. The same random
//       calls run in each (points with holes / a metatable / not a table, odd index and limit values, _sv with
//       __newindex, _sv or __saved_variables missing or not raw, mark_changed failing, table.insert replaced by a Lua
//       function, self nil). After every call: success, error text, returned value, the stored path (point identities),
//       __newindex log, mark_changed count. B and D must equal A exactly; C must equal A except the mark_changed count
//       and the __newindex log (verify runs both versions) and must count 0 mismatches.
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
#include "../hook/lua_native.h"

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
    if (argc < 4 || strcmp(argv[1], "scp")) { printf("usage: see the header\n"); return 2; }
    HMODULE lua = LoadLibraryA(argv[2]);
    if (!lua || !lnat::A.get(lua)) { printf("cannot load %s\n", argv[2]); return 2; }
    *(FARPROC*)&luaL_newstate_ = GetProcAddress(lua, "luaL_newstate"); *(FARPROC*)&luaL_openlibs_ = GetProcAddress(lua, "luaL_openlibs");
    *(FARPROC*)&luaL_loadstring_ = GetProcAddress(lua, "luaL_loadstring"); *(FARPROC*)&lua_close_ = GetProcAddress(lua, "lua_close");
    *(FARPROC*)&lua_setfield_ = GetProcAddress(lua, "lua_setfield");
    lnat::g_loadOrig = lnat::A.load;
    LARGE_INTEGER fq; QueryPerformanceFrequency(&fq); lnat::g_tickMs = 1000.0 / (double)fq.QuadPart;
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
