// Differential test for the source rebuild of the game's lua-5.1.5.dll.
// Loads ONE Lua dll (the game's original or our rebuild), runs the same battery, prints deterministic results to stdout.
// Run it against both dlls and diff the outputs: any difference is a behaviour difference.
//   lua_difftest.exe <lua dll> <reference lua dir> [bench]
// Sections: [radiant] the developer's additions (GC gate, second allocator, GC hook) and Coco's yield across a C call;
// [behaviour] a Lua battery (number formatting, strings/patterns, pairs order, sort, errors, coroutines, coercion);
// [bytecode] every .lua file under the reference dir compiled and dumped -> FNV-1a hash of the bytecode (identical
// parser/code generator => identical hashes); [bench] timings (not part of the diff).
#include <windows.h>
#include <cstdio>
#include <cstdint>
#include <cstring>
#include <string>
#include <vector>
#include <algorithm>

struct lua_State;
typedef int (*lua_CFunction)(lua_State*);
typedef int (*lua_Writer)(lua_State*, const void*, size_t, void*);
typedef void* (*lua_Alloc2)(void*, void*, size_t, size_t, lua_State*);
typedef void (*lua_GCHook)(lua_State*, int);
#define LUA_GLOBALSINDEX (-10002)

#define API(ret, name, args) typedef ret (*name##_t) args; static name##_t p_##name;
API(lua_State*, luaL_newstate, (void))
API(void, luaL_openlibs, (lua_State*))
API(int, luaL_loadbuffer, (lua_State*, const char*, size_t, const char*))
API(int, lua_pcall, (lua_State*, int, int, int))
API(const char*, lua_tolstring, (lua_State*, int, size_t*))
API(void, lua_settop, (lua_State*, int))
API(int, lua_gettop, (lua_State*))
API(void, lua_close, (lua_State*))
API(int, lua_dump, (lua_State*, lua_Writer, void*))
API(int, lua_gc, (lua_State*, int, int))
API(void, lua_setalloc2f, (lua_State*, lua_Alloc2, void*))
API(lua_Alloc2, lua_getalloc2f, (lua_State*, void**))
API(void, lua_setGChook, (lua_State*, lua_GCHook))
API(void, lua_pushcclosure, (lua_State*, lua_CFunction, int))
API(void, lua_setfield, (lua_State*, int, const char*))
API(void, lua_call, (lua_State*, int, int))
API(void, lua_pushvalue, (lua_State*, int))
API(int, lua_type, (lua_State*, int))
API(void, lua_pushstring, (lua_State*, const char*))
API(void*, lua_getallocf, (lua_State*, void**))
API(int, lua_objlen, (lua_State*, int))
API(int, luaL_ref, (lua_State*, int))
API(void, luaL_unref, (lua_State*, int, int))
API(void, lua_rawgeti, (lua_State*, int, int))
API(void, lua_rawset, (lua_State*, int))
API(int, lua_next, (lua_State*, int))
API(void, lua_getfield, (lua_State*, int, const char*))
API(void, lua_replace, (lua_State*, int))
API(void, lua_createtable, (lua_State*, int, int))
API(ptrdiff_t, lua_tointeger, (lua_State*, int))
API(void, lua_pushinteger, (lua_State*, ptrdiff_t))
API(int, lua_checkstack, (lua_State*, int))
API(lua_State*, lua_newthread, (lua_State*))
API(void, lua_xmove, (lua_State*, lua_State*, int))
#define LUA_REGISTRYINDEX (-10000)

static HMODULE g_dll;
template <class T> static bool res(T& p, const char* n) { p = (T)GetProcAddress(g_dll, n); if (!p) printf("MISSING EXPORT %s\n", n); return p != nullptr; }
#define R(name) ok &= res(p_##name, #name);

static std::string g_out;
static int l_out(lua_State* L) {                            // out(s): one result line
    size_t n; const char* s = p_lua_tolstring(L, 1, &n);
    g_out.append(s ? std::string(s, n) : "<nil>"); g_out.push_back('\n');
    return 0;
}
// rref(v) / runref(r) / rget(r): the registry reference API the game's C++ side (luabind) uses for its Lua handles
static int l_rref(lua_State* L) { p_lua_settop(L, 1); int r = p_luaL_ref(L, LUA_REGISTRYINDEX); char b[32]; sprintf_s(b, "%d", r); p_lua_pushstring(L, b); return 1; }
static int l_runref(lua_State* L) { size_t n; const char* s = p_lua_tolstring(L, 1, &n); p_luaL_unref(L, LUA_REGISTRYINDEX, atoi(s)); return 0; }
static int l_rget(lua_State* L) { size_t n; const char* s = p_lua_tolstring(L, 1, &n); p_lua_rawgeti(L, LUA_REGISTRYINDEX, atoi(s)); return 1; }
// rset(k, v) = registry[k] = v through lua_setfield (luaV_settable); rrawset(k, v) through lua_rawset (any key type);
// rgetk(k) = registry[k] (lua_getfield); rnext(k) = next(registry, k): the registry's HASH part (string / table keys)
static int l_rset(lua_State* L) { p_lua_settop(L, 2); p_lua_setfield(L, LUA_REGISTRYINDEX, p_lua_tolstring(L, 1, nullptr)); return 0; }
static int l_rrawset(lua_State* L) { p_lua_settop(L, 2); p_lua_rawset(L, LUA_REGISTRYINDEX); return 0; }
static int l_rgetk(lua_State* L) { p_lua_settop(L, 1); p_lua_getfield(L, LUA_REGISTRYINDEX, p_lua_tolstring(L, 1, nullptr)); return 1; }
static int l_rnext(lua_State* L) { p_lua_settop(L, 1); return p_lua_next(L, LUA_REGISTRYINDEX) ? 2 : 0; }
// cbox(v): a C closure holding v as its upvalue (luabind keeps userdata in C closures): box() returns it, box(x) replaces it
// (lua_replace into the upvalue: the forward barrier)
static int l_cbox_call(lua_State* L) {
    if (p_lua_gettop(L) >= 1) { p_lua_pushvalue(L, 1); p_lua_replace(L, -10002 - 1); return 0; }   // lua_upvalueindex(1)
    p_lua_pushvalue(L, -10002 - 1); return 1;
}
static int l_cbox(lua_State* L) { p_lua_settop(L, 1); p_lua_pushcclosure(L, l_cbox_call, 1); return 1; }
static int l_ccall(lua_State* L) {                          // ccall(f): call f through a C frame (lua_call, not pcall)
    p_lua_pushvalue(L, 1);
    p_lua_call(L, 0, 1);
    return 1;
}
// fpset(mask) -> old mask: our dll's fast-path switch (radiant_fastpaths_set, src\lradiant_fast.c); a no-op returning 0 on a
// dll without it, so a test that compares a run with the paths off and one with them on prints the same on every dll
typedef int (*fpset_t)(int);
static fpset_t g_fpset;
static int l_fpset(lua_State* L) { int m = (int)p_lua_tointeger(L, 1); p_lua_pushinteger(L, g_fpset ? g_fpset(m) : 0); return 1; }
// cmulti(n): returns 1..n (n <= 18, within the C function's LUA_MINSTACK); cgrow(k, n): lua_checkstack(k) first (moves the stack when it
// has to grow), then returns 10, 20, .. n*10 from the moved stack
static int l_cmulti(lua_State* L) { int n = (int)p_lua_tointeger(L, 1); if (n > 18) n = 18; for (int i = 1; i <= n; i++) p_lua_pushinteger(L, i); return n; }
static int l_cgrow(lua_State* L) {
    int k = (int)p_lua_tointeger(L, 1), n = (int)p_lua_tointeger(L, 2);
    if (!p_lua_checkstack(L, k)) return 0;
    for (int i = 1; i <= n; i++) p_lua_pushinteger(L, i * 10);
    return n;
}
// cthread(f): a thread made by lua_newthread (no Coco C stack, as the engine's and luabind's threads): coroutine.resume runs it on
// the caller's C stack and coroutine.yield returns -1 through the VM (luaD_precall's PCRYIELD), the stock 5.1 way
static int l_cthread(lua_State* L) { lua_State* co = p_lua_newthread(L); p_lua_pushvalue(L, 1); p_lua_xmove(L, co, 1); return 1; }

// ---- [radiant]
static long long g_a2Calls, g_a2WithL, g_a2Foreign; static lua_State* g_mainL; static void* g_ud;
static void* (*g_orig)(void*, void*, size_t, size_t);
static void* alloc2(void* ud, void* p, size_t os, size_t ns, lua_State* L) {
    g_a2Calls++; if (L) g_a2WithL++; if (ud != g_ud) g_a2Foreign++;
    return g_orig(ud, p, os, ns);
}
static long long g_hookBegin, g_hookEnd, g_hookBad;
static void gchook(lua_State*, int begin) { if (begin == 1) g_hookBegin++; else if (begin == 0) g_hookEnd++; else g_hookBad++; }

static int run_lua(lua_State* L, const char* code, const char* name) {
    if (p_luaL_loadbuffer(L, code, strlen(code), name) || p_lua_pcall(L, 0, 0, 0)) {
        const char* m = p_lua_tolstring(L, -1, nullptr);
        printf("LUA ERROR in %s: %s\n", name, m ? m : "?");
        p_lua_settop(L, 0);
        return 1;
    }
    return 0;
}

static const char* kBattery = R"LUA(
local function p(...) local t = {} for i = 1, select('#', ...) do t[#t+1] = tostring((select(i, ...))) end out(table.concat(t, '\t')) end
for _, v in ipairs({0, 1, -1, 0.1, 1/3, 2^53, 2^63, 1e15, 1e16, 1e100, 123456789012, -1e-300, 3/2, 10/2, 1e-5, 123.456}) do
  p('num', v, string.format('%.3f', v), string.format('%g', v), string.format('%5.1e', v), string.format('%.14g', v)) end
p('specials', tostring(1/0), tostring(-1/0), tostring(0/0) == tostring(0/0), tostring(-0))
p('fmt', string.format('%q', 'a\nb\0c"\\'), string.format('%-5s|%5s|', 'ab', 'cd'), string.format('%x %X %o %c', 255, 255, 8, 65))
p('fmt2', string.format('%5.2s|%-8.3f|%+d|% d|%05d|%d', 'abc', 3.14159, 5, 5, 42, 3.99))
p('find', string.find('hello world', 'o w'), string.find('hello', 'l+'), string.find('a.b', '.', 1, true), string.find('abc', 'x'))
p('match', string.match('key=val', '(%w+)=(%w+)'), string.match('  trim  ', '^%s*(.-)%s*$'), string.match('THE (quick) fox', '%((%a+)%)'), string.match('2024-01-02', '(%d+)-(%d+)-(%d+)'))
p('gsub', string.gsub('hello world', 'o', '0'), string.gsub('abc', '%w', '%0%0'), string.gsub('hello', '', '-'), string.gsub('a,b,,c', ',', ';', 2))
p('gsubrepl', string.gsub('$name is $age', '%$(%w+)', {name = 'Bob', age = 42}), string.gsub('abc', '%w', function(c) return c:upper() .. '.' end))
p('gmatch', (function() local r = {} for w in string.gmatch('one two  three', '%a+') do r[#r+1] = w end return table.concat(r, '|') end)())
p('balanced', string.match('x(a(b)c)y', '%b()'), string.find('THE (quick) fox', '%f[%a]%a+', 5))
p('str', string.rep('ab', 3), ('x'):rep(0), string.sub('hello', -3), string.sub('hello', 2, -2), string.byte('ABC', 1, -1))
p('str2', string.char(72, 105), string.upper('aBc'), string.lower('AbC'), string.len('\0\0'), ('%d'):format(42), string.reverse('abc'))
local t = {} for i, k in ipairs({'apple','banana','cherry','date','elder','fig','grape','x','y','z','id','name','count','value','uri','entity','component','stonehearth:job'}) do t[k] = i end
local keys = {} for k in pairs(t) do keys[#keys+1] = k end p('pairs', table.concat(keys, ','))
local u = {} for i = 1, 40 do u[i * 7 % 13 + 0.5] = i end local ks = {} for k, v in pairs(u) do ks[#ks+1] = tostring(k) end p('pairsnum', table.concat(ks, ','))
local mixed = {10, 20, 30, a = 1, b = 2, [3.5] = 'f', [true] = 't', [-1] = 'n'} local mk = {} for k in pairs(mixed) do mk[#mk+1] = tostring(k) end p('pairsmixed', table.concat(mk, ','))
local big = {} for i = 1, 200 do big['k' .. i] = i end for i = 1, 200, 3 do big['k' .. i] = nil end local bk = {} for k in pairs(big) do bk[#bk+1] = k end p('pairsbig', #bk, table.concat(bk, ',', 1, 30))
local arr = {5, 3, 8, 1, 9, 2, 7, 3, 3, 10, -1} table.sort(arr) p('sort', table.concat(arr, ','))
local arr2 = {'pear', 'Apple', 'banana', 'apple', 'Banana', 'cherry', 'APPLE'} table.sort(arr2, function(a, b) return a:lower() < b:lower() end) p('sortcmp', table.concat(arr2, ','))
local arr3 = {} for i = 1, 100 do arr3[i] = (i * 37) % 23 end table.sort(arr3, function(a, b) return a > b end) p('sortdesc', table.concat(arr3, ','))
local tt = {1, 2, 3} table.insert(tt, 4) table.insert(tt, 1, 0) table.remove(tt, 2) p('tbl', table.concat(tt, ','), #tt, table.maxn({[1]=1,[5]=5}), select('#', unpack({1, nil, 3})), #{1, 2, nil, 4})
p('math', math.floor(-3.5), math.ceil(-3.5), math.fmod(7, -3), math.fmod(-7, 3), 7 % -3, -7 % 3, math.sqrt(2), math.pow(2, 0.5), math.max(1, 5, 3), math.log(8, 2), math.log10(1000), math.exp(1), math.sin(1), math.atan2(1, 2))
p('math2', math.frexp(10), math.ldexp(0.5, 4), math.modf(-3.7), math.deg(math.pi), math.huge > 1e308, math.floor(2^31 + 0.5), math.tointeger)
local function e(f, ...) local ok, msg = pcall(f, ...) p('err', ok, msg) end
e(function() local x = nil; return x.y end)
e(function() return 1 + {} end)
e(function() error('custom', 0) end)
e(function() error('lvl1') end)
e(function() error('lvl2', 2) end)
e(function() local s = 'a' .. nil end)
e(function() return #nil end)
e(function() undefined_fn() end)
e(function() return ('x'):bad() end)
e(function() return math.min() end)
e(function() return string.rep() end)
e(function() return setmetatable({}, {__index = function(t, k) error('idx ' .. k) end}).foo end)
e(function() local t = setmetatable({}, {__newindex = function() error('ro', 2) end}) t.x = 1 end)
p('loadstring', loadstring('return +'))
p('loadstring2', loadstring('x = = 1', 'chunk'))
p('loadstring3', loadstring('local a = "unfinished'))
p('xpcall', xpcall(function() error('boom') end, function(m) return 'handled: ' .. m end))
local function va(...) return arg and arg.n, select('#', ...) end p('vararg', va(1, nil, 3))
local co = coroutine.create(function(a, b) local c = coroutine.yield(a + b) local d, e2 = coroutine.yield(c * 2) return d + e2 end)
p('co', coroutine.resume(co, 1, 2)) p('co', coroutine.resume(co, 10)) p('co', coroutine.resume(co, 3, 4)) p('co', coroutine.resume(co)) p('costatus', coroutine.status(co))
local gen = coroutine.wrap(function() for i = 1, 3 do coroutine.yield(i) end end) p('wrap', gen(), gen(), gen())
local cerr = coroutine.create(function() error('in co') end) p('coerr', coroutine.resume(cerr))
local cc = coroutine.create(function() local r = ccall(function() return coroutine.yield('through C') .. '!' end) return 'done:' .. r end)
p('cocoyield', coroutine.resume(cc)) p('cocoyield', coroutine.resume(cc, 'resumed')) p('cocostatus', coroutine.status(cc))
p('coerce', '10' + 1, '0x10' + 0, 10 .. 20, tonumber('  12  '), tonumber('1e2'), tonumber('z', 36), tonumber('ff', 16), tonumber(''), tonumber('1e'), tonumber('0x'), tonumber(nil))
p('concat', 1.5 .. '', 2^31 .. '', -2^31 .. '', 1e300 * 10 .. '', 0.1 + 0.2 .. '')
p('tconcat', table.concat({1, 2.5, 'x'}, '-'))
p('date', os.date('!%Y-%m-%d %H:%M:%S', 1000000000), os.time({year = 2020, month = 1, day = 1, hour = 12}) ~= nil)
p('mod', 5 % 3, -5 % 3, 5 % -3, 5.5 % 2, 2^-1074 > 0)
p('cmp', 'a' < 'b', 'A' < 'a', 'abc' < 'abd', '' < 'a', 'Z' < 'a', 1 < 2, 'a\0b' < 'a\0c')
p('meta', getmetatable('').__index == string, rawequal(string, string), rawlen, type(newproxy), type(gcinfo), type(module), type(setfenv), type(table.getn), type(loadlib))
p('env', type(getfenv(1)), getfenv(1) == _G, select('#', _VERSION), _VERSION)
local wk = setmetatable({}, {__mode = 'k'}) local key = {} wk[key] = 1 key = nil collectgarbage('collect') local cnt = 0 for _ in pairs(wk) do cnt = cnt + 1 end p('weak', cnt)
p('gc', type(collectgarbage('count')), collectgarbage('step', 0) ~= nil, collectgarbage('setpause', 200), collectgarbage('setstepmul', 200))
p('string.format.int', pcall(string.format, '%d', 'x'), string.format('%i', 7))
p('tostring-int', tostring(2^24), tostring(2^31), tostring(-2^53), tostring(1e14), tostring(123456789))
p('next', next({}), type(next), select(2, pcall(next, {}, 'nokey')))
p('select', select(-1, 'a', 'b', 'c'), select(2, 'a', 'b', 'c'))
p('string.dump', type(string.dump(function() return 1 end)))
-- GC: the exact finalization order of userdata with __gc (= the separation walk's output order), across many incremental
-- cycles with live and dead objects interleaved, plus a full collect. Any change in what atomic() separates, or in what
-- order, changes this sequence.
local ids = setmetatable({}, {__mode = 'k'})
local fin = {}
local proto = newproxy(true)
getmetatable(proto).__gc = function(u) fin[#fin+1] = ids[u] or -1 end
local keep = {}
for i = 1, 30000 do local u = newproxy(proto) ids[u] = i if i % 3 == 0 then keep[#keep+1] = u end end
for round = 1, 6 do
  for i = 1, 12000 do local u = newproxy(proto) ids[u] = 100000 * round + i if i % 7 == 0 then keep[#keep+1] = u end end
  if round % 2 == 0 then for j = 1, #keep, 5 do keep[j] = false end end
  for s = 1, 300 do collectgarbage('step', 4) end
  p('gcround', round, #fin)
end
keep = nil
collectgarbage('collect') collectgarbage('collect')
local h = 0 for i = 1, #fin do h = (h * 31 + fin[i]) % 2147483647 end
p('gcfin', #fin, h, fin[1], fin[#fin])
-- order-independent: the SET of finalized objects, and how many finalizers found their key already gone from the weak
-- table (5.1 keeps weak keys of objects being finalized: must be 0). Must match in every GC mode.
local miss = 0 for i = 1, #fin do if fin[i] == -1 then miss = miss + 1 end end
local srt = {} for i = 1, #fin do srt[i] = fin[i] end table.sort(srt)
local hs = 0 for i = 1, #srt do hs = (hs * 31 + srt[i]) % 2147483647 end
p('gcfinset', #srt, hs, miss)
)LUA";

// [fastpaths] our dll's exact VM fast paths (src\lradiant_fast.h), run with them ON (main() turns them on unless
// RADIANT_LUA_FASTPATHS is set): every line must match the original dll. Part 1: pairs / next (OP_TFORLOOP's inline next,
// luaH_next's last-key node). Only keys with deterministic hashes (strings, numbers, booleans) where the order is printed;
// table / userdata keys only through fpset A/B (same table, paths off then on) or order-independent results.
static const char* kFastNext = R"LUA(
local function p(...) local t = {} for i = 1, select('#', ...) do t[#t+1] = tostring((select(i, ...))) end out(table.concat(t, '\t')) end
local function h(s, acc) acc = acc or 0 for i = 1, #s do acc = (acc * 31 + s:byte(i)) % 2147483647 end return acc end
local function seq(t, lim)  -- the pairs sequence: count, hash of all pairs, the first `lim' pairs as text
  local r, acc, n = {}, 0, 0
  for k, v in pairs(t) do n = n + 1 local s = tostring(k) .. '=' .. tostring(v) acc = h(s .. ';', acc) if n <= (lim or 10) then r[#r+1] = s end end
  return n .. ':' .. acc .. ':' .. table.concat(r, ',')
end
-- f1: orders over key types and table shapes; deletions, dead keys (a full GC turns nil-valued keys dead), re-inserts, rehash
for _, n in ipairs({0, 1, 2, 3, 5, 8, 17, 31, 64, 100, 257}) do
  local s, num, neg, fr, mixed, holes = {}, {}, {}, {}, {}, {}
  for i = 1, n do s['key' .. i] = i num[i * 7919 + 13] = i neg[-i] = i fr[i + 0.25] = i mixed[i] = i mixed['m' .. i] = -i if i % 3 ~= 0 then holes[i] = i end end
  p('f1', n, seq(s), seq(num), seq(neg), seq(fr), seq(mixed), seq(holes))
end
p('f1b', seq({[true] = 1, [false] = 2, [0] = 3, [-0.5] = 4, [1e300] = 5, [-1e300] = 6, [2^53] = 7, x = 8, [''] = 9, [2^31] = 10, [-2^31] = 11}, 20))
local d = {} for i = 1, 200 do d['d' .. i] = i end
for i = 1, 200, 2 do d['d' .. i] = nil end p('f1c', seq(d))
collectgarbage('collect') p('f1d', seq(d))
for i = 1, 200, 4 do d['d' .. i] = i * 10 end p('f1e', seq(d))
for i = 201, 400 do d['d' .. i] = i end p('f1f', seq(d))
-- f2: changes during the traversal: allowed ones (assign / clear existing fields) and undefined-but-deterministic ones
-- (new fields, a cleared key put back after the collector made it dead), with full GCs inside the loop
local function mutate(n, mode, gcevery)
  local t = {} for i = 1, n do t['k' .. i] = i t[i * 3] = i end
  local acc, cnt = 0, 0
  local ok, err = pcall(function()
    for k, v in pairs(t) do
      cnt = cnt + 1 acc = h(tostring(k) .. '=' .. tostring(v) .. ';', acc)
      if mode == 1 then t[k] = v * 2
      elseif mode == 2 then t[k] = nil
      elseif mode == 3 then t['k' .. ((cnt * 7) % n + 1)] = nil t[(cnt * 5) % n * 3] = nil
      elseif mode == 4 then t[k] = nil t[k] = cnt
      elseif mode == 5 then t[k] = nil if cnt % 5 == 0 then t['new' .. cnt] = cnt end
      elseif mode == 6 then t[k] = nil collectgarbage('collect') t[k] = cnt
      elseif mode == 7 then t[k] = nil collectgarbage('collect') if cnt % 4 == 0 then for j = 1, 8 do t['g' .. cnt .. '_' .. j] = j end end
      end
      if gcevery > 0 and cnt % gcevery == 0 then collectgarbage('collect') end
      if cnt > 5 * n + 50 then break end
    end
  end)
  local rest = 0 for _ in pairs(t) do rest = rest + 1 end
  return cnt .. ':' .. acc .. ':' .. rest .. ':' .. tostring(ok) .. ':' .. tostring(err)
end
for _, n in ipairs({3, 10, 40, 150}) do for mode = 0, 7 do for _, ge in ipairs({0, 1, 7}) do p('f2', n, mode, ge, mutate(n, mode, ge)) end end end
-- f3: errors (raised from next's own frame: no position in the message) and bad iterator states
local function perr(f) local ok, e = pcall(f) return tostring(ok) .. ':' .. tostring(e) end
local t3 = {} for i = 1, 20 do t3['e' .. i] = i end
p('f3a', perr(function() for k in pairs(t3) do t3[k] = nil for j = 1, 64 do t3['grow' .. j] = j end end end))
local t3b = {a = 1, [5] = 2}
p('f3b', perr(function() return next(t3b, 'zz') end), perr(function() return next(t3b, 1.5) end), perr(function() return next(t3b, {}) end), perr(function() return next(t3b, 5) end))
p('f3c', perr(function() for k, v in next, t3b, 'nokey' do end end), perr(function() for k, v in next, {1, 2, 3}, 7 do end end))
p('f3d', perr(function() for k, v in pairs(nil) do end end), perr(function() for k, v in next, nil do end end), perr(function() for k, v in next, 5 do end end))
p('f3e', perr(function() local r = {} for k, v in next, {1, 2, 3, x = 4}, 2 do r[#r+1] = k .. '=' .. v end return table.concat(r, ',') end))
p('f3f', perr(function() local r = {} for a, b, c, d in pairs({x = 1}) do r[#r+1] = tostring(a) .. tostring(b) .. tostring(c) .. tostring(d) end return table.concat(r) end))
p('f3g', select('#', next({})), select('#', next({7})), next({7}))
-- f4: the hidden control variable changed through debug.setlocal (an existing key, a missing key, nil = restart)
for _, newkey in ipairs({'s17', 'nope', false}) do
  local t4 = {} for i = 1, 30 do t4['s' .. i] = i end
  local vis, jumped = {}, false
  local ok4, e4 = pcall(function()
    for k, v in pairs(t4) do
      vis[#vis+1] = k
      if not jumped and #vis == 3 then
        jumped = true
        local ci = 1 while debug.getlocal(1, ci) ~= '(for control)' do ci = ci + 1 end
        debug.setlocal(1, ci, newkey or nil)
      end
      if #vis > 100 then break end
    end
  end)
  p('f4', tostring(newkey), #vis, table.concat(vis, ','), ok4, e4)
end
-- f5: hooks: with a call / return hook the iterator call must be seen by the hook (stock path); line / count hooks
local t5 = {} for i = 1, 50 do t5['h' .. i] = i end
local function loop5() local s = 0 for k, v in pairs(t5) do s = s + v end for k, v in next, t5 do s = s + v end return s end
local function hookcount(mask, count, f)
  local ev = {}
  debug.sethook(function(e) ev[e] = (ev[e] or 0) + 1 end, mask, count)
  local r = f()
  debug.sethook()
  local o = {tostring(r)} for _, e in ipairs({'call', 'return', 'tail return', 'line', 'count'}) do o[#o+1] = e .. '=' .. (ev[e] or 0) end
  return table.concat(o, ' ')
end
p('f5', hookcount('c', 0, loop5)) p('f5', hookcount('r', 0, loop5)) p('f5', hookcount('cr', 0, loop5)) p('f5', hookcount('l', 0, loop5)) p('f5', hookcount('', 7, loop5))
p('f5b', hookcount('', 0, function()
  local s, calls = 0, 0
  for k, v in pairs(t5) do s = s + v if v == 25 then debug.sethook(function(e) calls = calls + 1 end, 'cr') end end
  debug.sethook()
  return s .. '/' .. calls
end))
-- f6: the C stack limit (LUAI_MAXCCALLS): a pairs loop at every level of a pcall recursion; the step that would exceed it raises
local t6 = {a = 1, b = 2, c = 3}
local maxd, msg6 = 0, nil
local function rec(d) for k in pairs(t6) do end maxd = d local ok, e = pcall(rec, d + 1) if not ok and not msg6 then msg6 = e end end
rec(1)
p('f6', maxd, msg6)
-- f7: Lua stack and CallInfo growth: in fresh coroutines the step that needs a bigger stack / CallInfo array grows it
-- (the heap size shows it, to the byte); frames of 1..70 locals, call depths 1..12
local t7 = {x = 1, y = 2}
collectgarbage('collect') collectgarbage('stop')
local g7 = {}
for nloc = 1, 70 do
  local names = {} for i = 1, nloc do names[i] = 'a' .. i end
  local f = loadstring('local t = ... local ' .. table.concat(names, ',') .. ' = 1 for k in pairs(t) do end return a1')
  local c = coroutine.create(f)
  local before = collectgarbage('count')
  coroutine.resume(c, t7)
  g7[#g7+1] = (collectgarbage('count') - before) * 1024
end
p('f7a', table.concat(g7, ','))
g7 = {}
local function nest(d) if d > 0 then return nest(d - 1) + 0 end for k in pairs(t7) do end return 0 end
for depth = 0, 12 do
  local c = coroutine.create(nest)
  local before = collectgarbage('count')
  coroutine.resume(c, depth)
  g7[#g7+1] = (collectgarbage('count') - before) * 1024
end
p('f7b', table.concat(g7, ','))
-- f7c/f7d: the same with a bare 'next' (no pairs() call that would grow the stack / CallInfo array first): here the
-- iterator step itself is the call that needs the room (a full CallInfo array at depth 6)
g7 = {}
local function nest7(d) if d > 0 then return nest7(d - 1) + 0 end for k in next, t7 do end return 0 end
for depth = 0, 20 do
  local c = coroutine.create(nest7)
  local before = collectgarbage('count')
  coroutine.resume(c, depth)
  g7[#g7+1] = (collectgarbage('count') - before) * 1024
end
p('f7c', table.concat(g7, ','))
g7 = {}
for nloc = 1, 70 do
  local names = {} for i = 1, nloc do names[i] = 'a' .. i end
  local f = loadstring('local t = ... local ' .. table.concat(names, ',') .. ' = 1 for k in next, t do end return a1')
  local c = coroutine.create(f)
  local before = collectgarbage('count')
  coroutine.resume(c, t7)
  g7[#g7+1] = (collectgarbage('count') - before) * 1024
end
p('f7d', table.concat(g7, ','))
-- f7e: the CallInfo array alone: the coroutine's stack is grown first (a frame of 150 locals), so at depth 6 only the
-- CallInfo array is full
local names7 = {} for i = 1, 150 do names7[i] = 'a' .. i end
local big7 = loadstring('local ' .. table.concat(names7, ',') .. ' = 1 return a1')
g7 = {}
for depth = 0, 20 do
  local c = coroutine.create(function(d) big7() coroutine.yield() return nest7(d) end)
  coroutine.resume(c, depth)
  local before = collectgarbage('count')
  coroutine.resume(c)
  g7[#g7+1] = (collectgarbage('count') - before) * 1024
end
p('f7e', table.concat(g7, ','))
collectgarbage('restart')
-- f8: GC timing: the loop's only regular GC check is the iterator call's (luaD_call); the inner stores grow tables
-- (allocations without a check of their own). The finalization order of the proxies made on the way shows any shift.
collectgarbage('collect')
local fin8 = {}
-- (each proxy carries its id in its environment table: a table keyed by the proxies, or newproxy's own weak table of
-- metatables, would hash by address and make the heap size, so the GC pace, differ from run to run)
local proto8 = newproxy(true) getmetatable(proto8).__gc = function(u) fin8[#fin8+1] = debug.getfenv(u).id end
local function proxy8(id) local u = newproxy(proto8) debug.setfenv(u, {id = id}) return u end
local src8 = {} for i = 1, 300 do src8['s' .. i] = i end
local keep8 = {}
for round = 1, 60 do
  local sink = {}
  keep8[round % 4 + 1] = sink
  for k, v in pairs(src8) do
    sink[k] = {v}
    if v % 50 == 0 then local u = proxy8(round * 1000 + v) if v % 100 == 0 then sink['u' .. v] = u end end
  end
end
keep8 = nil
collectgarbage('collect')
local h8 = 0 for i = 1, #fin8 do h8 = (h8 * 31 + fin8[i]) % 2147483647 end
p('f8', #fin8, h8, collectgarbage('count'))
-- f9: yields inside the loop body
local t9 = {} for i = 1, 20 do t9['y' .. i] = i end
local co9 = coroutine.wrap(function() for k, v in pairs(t9) do coroutine.yield(k) end return 'end' end)
local r9 = {} for i = 1, 21 do r9[#r9+1] = tostring(co9()) end
p('f9', table.concat(r9, ','))
-- f10: table / userdata / function keys (address hashes): the same table traversed with the paths off, then on
local tk = {} for i = 1, 400 do tk[{}] = i tk[newproxy()] = -i tk[function() return i end] = i * 2 end
local function order(t) local r = {} for k, v in pairs(t) do r[#r+1] = v end return table.concat(r, ',') end
local old = fpset(0) local A = order(tk) fpset(old) local B = order(tk)
local nvis = 0 for k, v in pairs(tk) do nvis = nvis + 1 if nvis % 3 == 0 then tk[k] = nil end if nvis % 50 == 0 then collectgarbage('collect') end end
collectgarbage('collect')
old = fpset(0) local C = order(tk) fpset(old) local D = order(tk)
p('f10', A == B, C == D, nvis, #A > 0)
)LUA";

// [fastpaths] part 2: C-function calls without the luaD_precall / luaD_poscall round trip (OP_CALL, luaD_call for
// metamethods and lua_call, luaD_precall's C branch for tail calls and coroutine bodies). cmulti(n) returns 1..n;
// cgrow(k, n) runs lua_checkstack(k) (moves the stack when it must grow) and returns 10, 20, .. n*10; ccall(f) = lua_call.
static const char* kFastCall = R"LUA(
local function p(...) local t = {} for i = 1, select('#', ...) do t[#t+1] = tostring((select(i, ...))) end out(table.concat(t, '\t')) end
local function h(s, acc) acc = acc or 0 for i = 1, #s do acc = (acc * 31 + s:byte(i)) % 2147483647 end return acc end
local function perr(f, ...) local r = {pcall(f, ...)} for i = 1, #r do r[i] = tostring(r[i]) end return table.concat(r, ':') end
-- c1: results: fewer than wanted (nil fill), more (dropped), multret into calls / tables / returns
local r = {}
for n = 0, 18 do
  local a, b, c = cmulti(n)
  local t = {cmulti(n)}
  r[#r+1] = tostring(a) .. ',' .. tostring(b) .. ',' .. tostring(c) .. ',' .. #t .. ',' .. select('#', cmulti(n)) .. ',' .. (cmulti(n) or '-')
end
p('c1', table.concat(r, ' '))
local function ret3(n) return cmulti(n) end
local function retmid(n) return 0, cmulti(n), 9 end
p('c1b', select('#', ret3(5)), select('#', retmid(5)), retmid(5), ({string.byte('abcdef', 1, -1)})[6], math.floor(1.5, 'x'), select('#', type(1)))
-- metamethods with C functions (luaD_call): __index / __newindex / __call / __concat / __lt / __unm / __le
local mt = {__index = rawget, __newindex = rawset, __call = type, __concat = rawequal, __lt = rawequal, __le = rawequal, __unm = type}
local o1, o2 = setmetatable({}, mt), setmetatable({}, mt)
o1.x = 5
p('c1c', o1.x, o1.y, o1(), o1(1), o1 .. o2, o1 .. o1, o1 < o2, o1 <= o1, -o1, rawget(o1, 'x'))
-- lua_call from C: ccall, gsub with a C replacement, sort with a C comparator (errors included)
p('c1d', ccall(function() return cmulti(4) end), (string.gsub('hello world', '%w+', string.upper)), (string.gsub('abc', '%w', string.byte)),
  perr(table.sort, {3, 1, 2}, rawequal), perr(ccall, function() return string.rep() end))
-- c2: errors and positions (ci->savedpc of the calling frame): OP_CALL, OP_TAILCALL, metamethod, pcall, error levels
local function lvl1() error('boom1') end
local function lvl2() error('boom2', 2) end
local function lvl2b() lvl2() end
p('c2', perr(function() local x = string.rep() return x end), perr(function() return string.rep() end), perr(string.rep),
  perr(function() local t = setmetatable({}, {__index = string.upper}) return t.x end), perr(lvl1), perr(lvl2b),
  perr(function() error() end), perr(error, 'top'), perr(error, 'lvl2', 2))
local function where() local i = debug.getinfo(1, 'nSl') local j = debug.getinfo(2, 'nSl') return i.what .. ':' .. tostring(i.name) .. ':' .. i.currentline .. '/' .. j.what .. ':' .. tostring(j.name) .. ':' .. j.currentline end
local function tbq() return debug.traceback('tb', 1) end
local function tbs() local s = debug.traceback('tb', 1) return s end
p('c2b', where(), (tbq():gsub('\n', '|')), (tbs():gsub('\n', '|')), (select(2, pcall(debug.traceback)):gsub('\n', '|')), (ccall(debug.traceback):gsub('\n', '|')))
-- c3: hooks: call / return / both / line / count, with C functions called every way; a return hook set and cleared
-- inside C calls (debug.sethook is one), a call hook set from a C-called Lua function
local ev, evh = {}, 0
local function rec(e) local i = debug.getinfo(2, 'nS') local s = e .. ':' .. (i and i.what or '?') .. ':' .. tostring(i and i.name) ev[s] = (ev[s] or 0) + 1 evh = h(s .. ';', evh) end
local function work()
  local s = 0
  for i = 1, 20 do
    s = s + math.floor(i / 3) + #tostring(i) + select('#', cmulti(i % 4))
    local t = setmetatable({}, mt) t.k = i s = s + t.k + (t.none and 1 or 0)
    s = s + ccall(function() return math.abs(-i) end)
    s = s + #(string.gsub('ab', '%w', string.upper))
  end
  return s
end
local function hooked(mask, count, f)
  ev, evh = {}, 0
  debug.sethook(rec, mask, count)
  local res = f()
  debug.sethook()
  local keys = {} for k in pairs(ev) do keys[#keys+1] = k end table.sort(keys)
  local o = {} for _, k in ipairs(keys) do o[#o+1] = k .. '=' .. ev[k] end
  return tostring(res) .. ' ' .. evh .. ' ' .. table.concat(o, ',')
end
p('c3', hooked('c', 0, work)) p('c3', hooked('r', 0, work)) p('c3', hooked('cr', 0, work)) p('c3', hooked('l', 0, work)) p('c3', hooked('', 5, work))
p('c3b', hooked('', 0, function()
  local s = work()
  debug.sethook(rec, 'r')            -- the return of sethook itself is hooked
  s = s + #tostring(s)
  debug.sethook()                    -- not hooked (cleared before its return)
  ccall(function() debug.sethook(rec, 'c') end)
  s = s + math.floor(2.5)
  debug.sethook(rec, 'cr', 3)
  s = s + work()
  debug.sethook()
  return s
end))
-- c4: stack and CallInfo growth BEFORE a C call (the step that needs room grows it; the heap size shows it to the
-- byte): frames of 1..70 locals; call depths 0..20 in a coroutine with a pre-grown stack (only the CallInfo array full);
-- the same for a metamethod's C function (luaD_call)
collectgarbage('collect') collectgarbage('stop')
local g = {}
for nloc = 1, 70 do
  local names = {} for i = 1, nloc do names[i] = 'a' .. i end
  local f = loadstring('local t = ... local ' .. table.concat(names, ',') .. ' = 1 local x = type(t) return a1')
  local c = coroutine.create(f)
  local before = collectgarbage('count')
  coroutine.resume(c, 7)
  g[#g+1] = (collectgarbage('count') - before) * 1024
end
p('c4a', table.concat(g, ','))
local names4 = {} for i = 1, 150 do names4[i] = 'a' .. i end
local big4 = loadstring('local ' .. table.concat(names4, ',') .. ' = 1 return a1')
local mt4 = setmetatable({}, {__index = rawget})
local function nestc(d) if d > 0 then return nestc(d - 1) + 0 end return type(d) == 'number' and 0 or 1 end
local function nestm(d) if d > 0 then return nestm(d - 1) + 0 end return mt4.k == nil and 0 or 1 end
for _, nf in ipairs({nestc, nestm}) do
  g = {}
  for depth = 0, 20 do
    local c = coroutine.create(function(d) big4() coroutine.yield() return nf(d) end)
    coroutine.resume(c, depth)
    local before = collectgarbage('count')
    coroutine.resume(c)
    g[#g+1] = (collectgarbage('count') - before) * 1024
  end
  p('c4b', table.concat(g, ','))
end
-- c5: stack and CallInfo moved INSIDE the C call (results are written to the moved stack): fresh coroutines
local function deep(n) if n == 0 then return 0 end return 1 + deep(n - 1) end
g = {}
for _, k in ipairs({10, 100, 1000, 5000}) do
  local c = coroutine.create(function() local a, b, c, d, e = cgrow(k, 5) local x, y = cgrow(k, 1) return a, b, c, d, e, x, y end)
  local before = collectgarbage('count')
  local res = {coroutine.resume(c)}
  for i = 1, #res do res[i] = tostring(res[i]) end
  g[#g+1] = table.concat(res, ',') .. '/' .. (collectgarbage('count') - before) * 1024
  c = coroutine.create(function() return ccall(function() return deep(k) end), cmulti(3) end)
  before = collectgarbage('count')
  res = {coroutine.resume(c)}
  for i = 1, #res do res[i] = tostring(res[i]) end
  g[#g+1] = table.concat(res, ',') .. '/' .. (collectgarbage('count') - before) * 1024
end
p('c5', table.concat(g, ' '))
collectgarbage('restart')
-- c6: limits: the C stack (LUAI_MAXCCALLS) through lua_call / gsub; LUAI_MAXCALLS with a C call at every level
local maxd, msg = 0, nil
local function r6(d) maxd = d return ccall(function() return r6(d + 1) end) end
local ok6, e6 = pcall(r6, 1)
local maxd2 = 0
local function g6(d) maxd2 = d return (string.gsub('x', 'x', function() return g6(d + 1) end)) end
local ok6b, e6b = pcall(g6, 1)
local maxd3 = 0
local function s6(d) maxd3 = d local x = type(d) return 1 + s6(d + 1) end
local ok6c, e6c = pcall(s6, 1)
p('c6', maxd, ok6, e6, maxd2, ok6b, e6b, maxd3, ok6c, e6c)
-- c7: yields: coroutine.yield is a C function (OP_CALL returns from the VM); C functions as coroutine bodies (Coco allows
-- them: luaD_precall's C branch from resume);
-- yields through metamethods and lua_call (an error without a C stack of its own, a yield with one)
local co = coroutine.create(function(a) local b, c = coroutine.yield(a + 1, 'y') local d = coroutine.yield(b * c) return d, cmulti(2) end)
local o7 = {}
for _, args in ipairs({{5}, {3, 4}, {'end'}, {}}) do local rr = {coroutine.resume(co, unpack(args))} for i = 1, #rr do rr[i] = tostring(rr[i]) end o7[#o7+1] = table.concat(rr, ',') end
p('c7', table.concat(o7, ' '), coroutine.status(co))
local function rs(c, ...) local rr = {coroutine.resume(c, ...)} for i = 1, #rr do rr[i] = type(rr[i]) == 'table' and 'tbl' or tostring(rr[i]) end return table.concat(rr, ',') end
local cy = coroutine.create(coroutine.yield)
p('c7b', rs(cy, 1, 2), rs(cy, 3), coroutine.status(cy), rs(coroutine.create(type), 5), rs(coroutine.create(cmulti), 4), coroutine.wrap(cmulti)(4), perr(coroutine.resume, coroutine.running()))
local function yres(f) local c = coroutine.create(f) return rs(c) .. '|' .. coroutine.status(c) end
p('c7c', yres(function() local t = setmetatable({}, {__index = coroutine.yield}) return t.x end),
  yres(function() return ccall(function() return coroutine.yield('in-ccall') end) end),
  yres(function() return (string.gsub('ab', '%w', coroutine.yield)) end))
local wr = coroutine.wrap(function() for i = 1, 3 do coroutine.yield(i, cmulti(i)) end return 'done' end)
p('c7d', wr(), wr(), wr(), wr())
-- c7e: threads without a C stack of their own (lua_newthread): coroutine.yield returns -1 and OP_CALL leaves the VM
-- (PCRYIELD); yields across a metamethod or lua_call raise the error there
local th = cthread(function(a) local b, c = coroutine.yield(a + 1, cmulti(2)) local d = coroutine.yield(b .. c, type(b)) return d, select('#', cmulti(3)) end)
local o7e = {rs(th, 5), rs(th, 'x', 'y'), rs(th, 'z'), rs(th), coroutine.status(th)}
local function cres(f) local t = cthread(f) return rs(t) .. '|' .. coroutine.status(t) end
p('c7e', table.concat(o7e, ' '), cres(function() local t = setmetatable({}, {__index = coroutine.yield}) return t.x end),
  cres(function() return ccall(function() return coroutine.yield('in-ccall') end) end), cres(function() return (string.gsub('ab', '%w', coroutine.yield)) end),
  cres(function() for i = 1, 3 do coroutine.yield(i) end end), cres(coroutine.yield))
-- c8: GC timing: allocating C calls through OP_CALL and luaD_call (metamethods, lua_call) between incremental steps;
-- the finalization order of the proxies made on the way shows any shift
collectgarbage('collect')
local fin8 = {}
local proto8 = newproxy(true) getmetatable(proto8).__gc = function(u) fin8[#fin8+1] = debug.getfenv(u).id end
local function proxy8(id) local u = newproxy(proto8) debug.setfenv(u, {id = id}) return u end
local keep8 = {}
local mt8 = {__index = function(t, k) return k end, __concat = function(a, b) return 'c' end}
for round = 1, 60 do
  local sink = {}
  keep8[round % 3 + 1] = sink
  for i = 1, 150 do
    local u = proxy8(round * 1000 + i)
    if i % 9 == 0 then sink[#sink+1] = u end
    sink[#sink+1] = string.format('%d:%d', round, i)
    sink[#sink+1] = ccall(function() return string.rep('x', i % 23) end)
    sink[#sink+1] = tostring(setmetatable({}, mt8).zz)
  end
end
collectgarbage('collect')
local hs8 = 0 for i = 1, #fin8 do hs8 = h(tostring(fin8[i]) .. ',', hs8) end
p('c8', #fin8, hs8)
-- c8b: a loop whose only GC check is luaD_call's after a C metamethod (the stores grow the table without a check of
-- their own): the table size at which each finalizer runs shows the collector's pace
collectgarbage('collect')
local sink8b, when8b = {}, {}
local proto8b = newproxy(true) getmetatable(proto8b).__gc = function(u) when8b[#when8b+1] = #sink8b end
for i = 1, 300 do newproxy(proto8b) end
local mx8 = setmetatable({}, {__index = rawequal})
for i = 1, 200000 do sink8b[i] = mx8.k end
local wh8 = 0 for i = 1, #when8b do wh8 = h(when8b[i] .. ',', wh8) end
p('c8b', #when8b, when8b[1], when8b[#when8b], wh8)
)LUA";

// [fastpaths] part 3: number -> string (luaV_tostring: tostring, .., table.concat, lua_tolstring) for integers below 1e14
// without sprintf("%.14g"); everything else (fractions, |n| >= 1e14, -0 included as an integer, inf, nan) printed as the
// original does. test\num2str_test.cpp covers the whole double range offline; this checks the paths into luaV_tostring.
// Exact decimal ties at the 15th digit (123456789012345, k / 2^15 with 15 digits) are in kCrtTies below (the fast path
// never rounds).
static const char* kFastNum = R"LUA(
local function p(...) local t = {} for i = 1, select('#', ...) do t[#t+1] = tostring((select(i, ...))) end out(table.concat(t, '\t')) end
local function h(s, acc) acc = acc or 0 for i = 1, #s do acc = (acc * 31 + s:byte(i)) % 2147483647 end return acc end
local z = 0 z = -z            -- a real -0 (the compiler folds the literal -0 into the constant 0)
local inf, nan = 1 / 0, z / z
local edge = {0, z, 1, -1, 9, 10, 11, 99, 100, 101, -99, -100, 2^31 - 1, 2^31, -2^31, 2^32, 2^53, -2^53, 2^53 + 2, 2^63, 2^64,
  99999999999999, -99999999999999, 1e14, -1e14, 1e14 - 0.5, 1e14 + 2, 123456789012344, 12345678901234, 1e15, 1e16, 1e100, -1e300,
  0.5, -0.5, 1.5, 2.5, 0.1, 1 / 3, -2 / 3, 1e-5, 1e-300, 4.9e-324, 2.2250738585072014e-308, 1.7976931348623157e308, inf, -inf, nan, -nan}
local r = {} for i, v in ipairs(edge) do r[i] = tostring(v) end p('n1', table.concat(r, ' '))
r = {} for k = 0, 16 do local c = 10 ^ k r[#r+1] = tostring(c - 1) .. '/' .. (c .. '') .. '/' .. tostring(-c - 1) end p('n1b', table.concat(r, ' '))
r = {} for k = 0, 64 do local c = 2 ^ k r[#r+1] = (c - 1) .. '/' .. c .. '/' .. -(c + 1) end p('n1c', table.concat(r, ' '))
-- every way into luaV_tostring: tostring, .., table.concat, string.format('%s'), string library arguments (lua_tolstring),
-- number keys concatenated, error values
p('n2', 'id_' .. 42, 42 .. '', z .. '|' .. -z, table.concat({1, -2, z, 3.5, 1e14, 7}, ','), string.format('%s|%s|%s', 17, z, 0.25),
  string.len(z), string.len(-123456), string.rep(12, 3), string.upper(1e15), (string.gsub(123321, 2, 'x')), ('x'):rep(3) .. 3,
  select(2, pcall(error, 12345)) .. '', #tostring(nan))
-- a sweep (the hash shows any byte), then the same values again with the path off and on in the same state
local function sweep()
  local acc, n = 0, 0
  for i = -30000, 30000 do
    local a, b, c, d = tostring(i), i * 1048576 .. '', (i / 7) .. '', tostring(i * 1e9 + i)
    acc = h(a .. b .. c .. d .. ';', acc) n = n + 4
  end
  for k = 1, 2000 do local v = (k * 2654435761) % 4294967296 acc = h(tostring(v) .. tostring(-v * 1000) .. tostring(v / 7) .. tostring(v * 2^40) .. ',', acc) n = n + 4 end
  return n, acc
end
local n3, a3 = sweep()
local old = fpset(0) local _, b3 = sweep() fpset(4) local _, c3 = sweep() fpset(old)
p('n3', n3, a3, a3 == b3, a3 == c3)
)LUA";

// [fastpaths] number formatting ties: the original dll's static UCRT (VS 2015) rounds an exact decimal tie half away from
// zero, the UCRT of today's SDK half to even; build_lua.cmd links legacy_stdio_float_rounding.obj for the original's rule
// (tostring / .. / lua_tolstring = "%.14g", and string.format). Without it ct1, ct3, ct4 differ (RESULTS.md, "CRT ties").
static const char* kCrtTies = R"LUA(
local function p(...) local t = {} for i = 1, select('#', ...) do t[#t+1] = tostring((select(i, ...))) end out(table.concat(t, '\t')) end
local function h(s, acc) acc = acc or 0 for i = 1, #s do acc = (acc * 31 + s:byte(i)) % 2147483647 end return acc end
-- ties at the 15th significant digit: 15-digit integers ending in 5, 16 ending in 50, 17 ending in 500, M / 2^j
p('ct1', 123456789012345, -123456789012345, 100000000000005, 999999999999995, 1234567890123450, -1234567890123450,
  12345678901234500, 36028797018963500, 12345678901234.5, -12345678901234.5, 2^-21, -(2^-21), 1.5 * 2^-30, 0.0625 * 3,
  1234567890123.25, 99999999999999.5, -99999999999999.5)
-- the same values one ulp off the tie each way round by their exact digits in both
local function ulp(x) local m, e = math.frexp(x) return 2 ^ (e - 53) end
local r = {}
for _, t in ipairs({123456789012345, 12345678901234.5, 1234567890123.25, 2^-21, 99999999999999.5}) do
  r[#r+1] = tostring(t - ulp(t)) .. '/' .. tostring(t + ulp(t))
end
p('ct2', table.concat(r, ' '))
-- string.format ties
p('ct3', string.format('%.0f %.0f %.0f %.0f %.1f %.1f %.2f %.2f %.3g %.1e %5.1f %.3f %g %.2e', 0.5, 1.5, 2.5, -2.5, 0.25, -0.35,
  1.125, 1.375, 2.5, 1.25, -0.25, 0.0625, 1e-5 * 1.5, 1.125))
-- sweeps: tostring of i / 2^15 (13,362 of 60,001 are ties), '%.3f' of i / 1024 (a tie every 64), i * 1e10 + 5, M / 2^j
local acc, nt = 0, 0
for i = -30000, 30000 do
  acc = h(tostring(i * 3.0517578125e-05) .. string.format('%.3f', i / 1024) .. tostring(i * 1e10 + 5) .. ';', acc) nt = nt + 3
end
for j = 1, 21 do
  local v = 1e14 / 5 ^ j
  local base = v - v % 2   -- even: M = base + m is odd; a tie when v <= M < 10 v (M * 5^j has 15 digits), else a non-tie
  for m = 1, 4001, 2 do local x = (base + m) * 2 ^ -j acc = h(tostring(x) .. tostring(-x) .. ',', acc) nt = nt + 2 end
end
p('ct4', nt, acc)
)LUA";

// [gentorture] generational-GC torture tests. Every printed result is independent of GC timing, so it must match the
// original dll exactly in every GC mode. Run with RADIANT_LUA_GCMODE=gen + a tiny nursery (many young collections) and
// a low RADIANT_LUA_GCMINORMAJOR (many minor<->major switches), on the gendebug build (heap check after each collection).
static const char* kGenTorture = R"LUA(
local function p(...) local t = {} for i = 1, select('#', ...) do t[#t+1] = tostring((select(i, ...))) end out(table.concat(t, '\t')) end
local function churn(n) local t = {} for i = 1, n do t[i] = {i, 'c' .. (i % 13)} end return #t end
local strong = {}
-- 1. an old table keeps receiving young values (backward barrier, touched1/touched2)
local old = {} for i = 1, 2000 do old[i] = {v = i} end
churn(20000)
for r = 1, 20 do churn(3000) for i = 1, 2000, 7 do old[i] = {v = i * r, s = 'r' .. r .. '_' .. i} end end
local s1 = 0 for i = 1, 2000 do s1 = s1 + old[i].v end
p('t1', s1, old[7].s, old[1996].s)
-- 2. old closures whose upvalue gets young tables (OP_SETUPVAL forward barrier, old0)
local function mk() local c = {n = 0} return function(x) if x then c = x end return c end end
local cs = {} for i = 1, 500 do cs[i] = mk() end
churn(20000)
for r = 1, 15 do churn(2000) for i = 1, 500, 3 do cs[i]({n = r * i}) end end
local s2 = 0 for i = 1, 500 do s2 = s2 + cs[i]().n end
p('t2', s2)
-- 3. suspended coroutines with open upvalues captured by closures that escape into an old table
local esc, cos = {}, {}
for i = 1, 200 do
  cos[i] = coroutine.create(function(a)
    local x, y = {a}, 'v' .. a
    esc[#esc + 1] = function() return x[1], y end
    for k = 1, 10 do x = {x[1] + 1}; y = y .. 'x'; coroutine.yield(k) end
    return 'done'
  end)
end
for r = 1, 12 do churn(1500) for i = 1, 200 do coroutine.resume(cos[i], i) end end
local s3, l3 = 0, 0 for i = 1, #esc do local a, b = esc[i]() s3 = s3 + a l3 = l3 + #b end
p('t3', #esc, s3, l3, coroutine.status(cos[1]), coroutine.status(cos[200]))
-- 4. weak tables (k, v, kv): after full collections only strongly held entries remain
local wk, wv, wkv = setmetatable({}, {__mode = 'k'}), setmetatable({}, {__mode = 'v'}), setmetatable({}, {__mode = 'kv'})
for i = 1, 3000 do
  local k, v = {i}, {i}
  wk[k] = i wv[i] = v wkv[k] = v
  if i % 4 == 0 then strong[#strong + 1] = k strong[#strong + 1] = v end
  if i % 50 == 0 then churn(300) end
end
collectgarbage('collect') collectgarbage('collect')
local nk, nv, nkv = 0, 0, 0
for _ in pairs(wk) do nk = nk + 1 end for _ in pairs(wv) do nv = nv + 1 end for _ in pairs(wkv) do nkv = nkv + 1 end
p('t4', nk, nv, nkv)
-- 5. finalizers that resurrect objects into an old table; dropped again they are freed without a second finalization
local grave = {} local fins = 0
local pr = newproxy(true) getmetatable(pr).__gc = function(u) fins = fins + 1 grave[#grave + 1] = u end
for i = 1, 2000 do local u = newproxy(pr) if i % 10 == 0 then strong[#strong + 1] = u end if i % 100 == 0 then churn(200) end end
collectgarbage('collect') collectgarbage('collect')
local n5 = #grave
for i = 1, #grave do grave[i] = nil end
collectgarbage('collect') collectgarbage('collect')
p('t5', n5, fins, #grave)
-- 6. interned strings dropped and re-created, stored into an old table
local st = {}
for r = 1, 10 do for i = 1, 500 do st[i] = 'str' .. (i % 97) .. '_' .. (r % 3) end churn(2000) end
local cat = 0 for i = 1, 500 do cat = cat + #st[i] end
p('t6', cat, st[1], st[500])
-- 7. metatables replaced on old tables
local objs = {} for i = 1, 300 do objs[i] = setmetatable({}, {__index = {k = i}}) end
churn(20000)
for r = 1, 10 do churn(2000) for i = 1, 300, 2 do setmetatable(objs[i], {__index = {k = i * 10 + r}}) end end
local s7 = 0 for i = 1, 300 do s7 = s7 + objs[i].k end
p('t7', s7)
-- 8. a registry-like array with a LIFO free list (luaL_ref / luaL_unref pattern)
local reg, free, live = {}, 0, {}
local function ref(v) local r if free ~= 0 then r = free free = reg[r] else r = #reg + 1 end reg[r] = v return r end
local function unref(r) reg[r] = free free = r end
for r = 1, 30 do
  for i = 1, 1000 do live[#live + 1] = ref({r, i}) end
  churn(500)
  for i = 1, 700 do unref(table.remove(live)) end
end
local s8 = 0 for i = 1, #live do s8 = s8 + reg[live[i]][1] * 1000 + reg[live[i]][2] end
p('t8', #live, s8)
-- 9. a long promoted chain whose head keeps being replaced
local chain = nil for i = 1, 5000 do chain = {next = chain, v = i} end
churn(20000)
for r = 1, 20 do churn(2000) chain = {next = chain.next, v = 100000 + r} end
local c9, s9, n9 = 0, 0, chain while n9 do c9 = c9 + 1 s9 = s9 + n9.v n9 = n9.next end
p('t9', c9, s9)
-- 10. globals rewritten with young values
for r = 1, 50 do _G['gt_' .. (r % 10)] = {r} churn(400) end
local s10 = 0 for i = 0, 9 do s10 = s10 + _G['gt_' .. i][1] end
p('t10', s10)
-- 12. the REAL registry through luaL_ref/luaL_unref (the C++ side's handles): registry card table in gen mode.
-- Grow it big (array part), age it, then churn refs with young values across many young collections.
local hold = {}
for i = 1, 40000 do hold[#hold + 1] = rref({0, i}) end
churn(20000)
for r = 1, 40 do
  for i = 1, 600 do hold[#hold + 1] = rref({r, i, 's' .. (i % 17)}) end
  churn(800)
  for i = 1, 450 do runref(table.remove(hold, (i * 37) % #hold + 1)) end
end
local s12, c12 = 0, 0
for i = 1, #hold do local v = rget(hold[i]) c12 = c12 + 1 s12 = s12 + v[1] * 100000 + v[2] end
p('t12', #hold, c12, s12)
-- 13. the registry's HASH part: young values under string keys (lua_setfield, lua_rawset) and young TABLE keys
-- (lua_rawset: the key store in luaH_newkey), rewritten across many young collections; read back order-independently
for r = 1, 30 do
  for i = 1, 40 do rset('t13k' .. (i % 25), {r, i}) end
  for i = 1, 40 do rrawset('t13q' .. (i % 31), {i, r}) end
  for i = 1, 6 do rrawset({tag13 = r * 10 + i}, {r}) end
  churn(300)
end
-- then only existing keys rewritten (no resize, so the registry stays black and untouched): many young collections
-- where the hash part's young values are reachable only through the hash-dirty flag. The full collection + a whole step
-- first put gen mode in minor mode (t12's allocation can otherwise leave a major cycle running through this whole phase;
-- a full collection alone leaves the next cycle a major one too - lgc.c luaC_fullgc - self-test 3 at nursery 16)
collectgarbage('collect') collectgarbage('step', 1000000)
for r = 31, 90 do
  for i = 1, 40 do rset('t13k' .. (i % 25), {r, i}) end
  for i = 1, 40 do rrawset('t13q' .. (i % 31), {i, r}) end
  churn(800)
end
local s13, n13, k13 = 0, 0, 0
for i = 0, 24 do s13 = s13 + rgetk('t13k' .. i)[1] * 100 + rgetk('t13k' .. i)[2] end
for i = 0, 30 do s13 = s13 + rgetk('t13q' .. i)[2] * 100 + rgetk('t13q' .. i)[1] end
local dead13 = {}
do local k, v = rnext(nil)
  while k ~= nil do
    if type(k) == 'table' and k.tag13 then n13 = n13 + 1 k13 = k13 + k.tag13 + v[1] dead13[#dead13 + 1] = k end
    k, v = rnext(k)
  end
end
for i = 1, #dead13 do rrawset(dead13[i], nil) end
for i = 0, 24 do rset('t13k' .. i, nil) end
for i = 0, 30 do rset('t13q' .. i, nil) end
p('t13', s13, n13, k13)
-- 14. finalizable udata whose metatable and env are young tables reachable only through the udata: they must stay
-- alive while it waits for its finalizer, also across young collections (slow finalizer pace) and major cycles; the
-- finalizer reads both. Every 50th one resurrects its udata once (a finalizer never runs twice).
local s14, n14, res14 = 0, 0, {}
local function fin14(u)
  local mt, e = getmetatable(u), debug.getfenv(u)
  s14 = s14 + mt.data[1] + e.v[1] + #mt.data[2] n14 = n14 + 1
  if mt.data[1] % 50 == 0 then res14[#res14 + 1] = u end
end
local hold14 = {}
for r = 1, 25 do
  for i = 1, 400 do
    local k = r * 1000 + i
    local u = newproxy(true)
    local mt = getmetatable(u) mt.__gc = fin14 mt.data = {k, 'd' .. k}
    debug.setfenv(u, {v = {k * 2}})
    if i % 9 == 0 then hold14[#hold14 + 1] = u end
  end
  churn(600)
  if r % 3 == 0 then for j = 1, #hold14, 2 do hold14[j] = false end end
end
hold14 = nil
collectgarbage('collect') collectgarbage('collect')
local nres = #res14 res14 = nil
collectgarbage('collect') collectgarbage('collect')
p('t14', n14, s14, nres)
-- 15. registry ARRAY GROWTH in minor mode: refs appended past the array end land in the hash part (young values, hash
-- flag) until a rehash moves them into a grown array; their young marks must move with them (ltable.c resize ->
-- luaC_regresized). Starts in minor mode (full collection + a whole step, see t13; self-test 7 at nursery 16), 40k
-- refs: the free list, then appends past 65536.
collectgarbage('collect') collectgarbage('step', 1000000)
local hold15 = {}
for r = 1, 40 do
  for i = 1, 1000 do hold15[#hold15 + 1] = rref({r, i}) end
  churn(200)
end
local s15 = 0
for i = 1, #hold15 do local v = rget(hold15[i]) s15 = s15 + v[1] * 1000 + v[2] end
for i = 1, #hold15 do runref(hold15[i]) end
p('t15', #hold15, s15)
-- 16. userdata kept young longer (gen mode, RADIANT_LUA_GCUDATAAGE > 2): young userdata held only by holders that turn
-- old while the userdata are still young - an old table (touched by the stores), an old weak-value table, registry refs,
-- young C closures (luabind keeps userdata as C-closure upvalues) and Lua closure upvalues. Ids are read back through
-- each userdata's env table; dropped ones must be finalized once and leave the weak table.
-- (The step after the collect: a full collection in gen mode leaves a major cycle to run - lgc.c luaC_fullgc - and this
-- test needs minor mode from its start, or its young collections come too late to see it: self-test 9.)
collectgarbage('collect') collectgarbage('step', 1000000)
local fin16 = 0
local pr16 = newproxy(true) getmetatable(pr16).__gc = function(u) fin16 = fin16 + 1 end
local function mk16(id) local u = newproxy(pr16) debug.setfenv(u, {id = id}) return u end
local function up16(u) return function() return u end end
local t16, w16, r16, c16, l16, wn16, made16 = {}, setmetatable({}, {__mode = 'v'}), {}, {}, {}, 0, 0
churn(20000)
for r = 1, 24 do
  for i = 1, 40 do
    local id = r * 100 + i
    t16[i] = mk16(id)
    local u = mk16(id + 50000) wn16 = wn16 + 1 w16[wn16] = u if i % 2 == 0 then t16[40 + i / 2] = u end
    if r16[i] then runref(r16[i]) end r16[i] = rref(mk16(id + 100000))
    c16[i] = cbox(mk16(id + 200000))
    l16[i] = up16(mk16(id + 300000))
    made16 = made16 + 5
  end
  for k = 1, 8 do churn(600) end
end
local s16 = 0
for i = 1, 40 do
  s16 = s16 + debug.getfenv(t16[i]).id + debug.getfenv(rget(r16[i])).id + debug.getfenv(c16[i]()).id + debug.getfenv(l16[i]()).id
end
for i = 41, 60 do s16 = s16 + debug.getfenv(t16[i]).id end
for i = 1, 40 do runref(r16[i]) end
r16, c16, l16 = nil, nil, nil
collectgarbage('collect') collectgarbage('collect')
local n16 = 0 for _ in pairs(w16) do n16 = n16 + 1 end
p('t16', made16, s16, n16, fin16, #t16)
t16 = nil
-- 11. collectgarbage API in any mode
collectgarbage('step', 0) collectgarbage('step', 100)
p('t11', type(collectgarbage('count')), collectgarbage('collect'), #strong)
)LUA";

// [sepsweep] item 21 (lgc.c "separate in the sweep", lua_gc_sepsweep). Each chunk runs in a FRESH Lua state (so a pinned
// table living one cycle longer in one chunk cannot shift the GC timing of the next) and must print exactly what the
// original dll prints. Lines marked (t) depend on GC step timing: equal only if the collector's timing is exact.
// Tables keyed by userdata are made big enough up front (newtab = lua_createtable): their rehash points depend on pointer
// hashes, i.e. on heap addresses, which differ between the dlls - a rehash allocates and would shift the GC timing.
static const char* kSepPrelude = R"LUA(
function p(...) local t = {} for i = 1, select('#', ...) do t[#t+1] = tostring((select(i, ...))) end out(table.concat(t, '\t')) end
function hash(a) local h = 0 for i = 1, #a do h = (h * 31 + a[i]) % 2147483647 end return h end
)LUA";
static const char* kSepChunks[] = {
// a. finalizers find their userdata still a weak KEY and already gone as a weak VALUE (5.1 keeps keys of userdata being
//    finalized, clears values); across incremental cycles and a full collect
R"LUA(
local wk, wv = setmetatable(newtab(65536), {__mode = 'k'}), setmetatable({}, {__mode = 'v'})
local n, okk, okv = 0, 0, 0
local pr = newproxy(true)
getmetatable(pr).__gc = function(u)
  n = n + 1
  local id = wk[u]
  if id ~= nil then okk = okk + 1 if wv[id] == nil then okv = okv + 1 end end
end
local keep = {}
for r = 1, 8 do
  for i = 1, 6000 do local id = r * 10000 + i local u = newproxy(pr) wk[u] = id wv[id] = u if i % 4 == 0 then keep[#keep + 1] = u end end
  for j = 1, #keep, 3 do keep[j] = false end
  for s = 1, 250 do collectgarbage('step', 2) end
  p('sep_a(t)', r, n, okk, okv)
end
keep = nil
collectgarbage('collect') collectgarbage('collect')
local live = 0 for _ in pairs(wk) do live = live + 1 end
p('sep_a', n, okk, okv, live)
)LUA",
// b. resurrection through a weak key in every phase: after each single step, a weak-key table of finalizable userdata
//    is iterated and some keys are stored strongly. Every finalizer runs exactly once; the resurrected stay valid.
//    Nothing allocates inside the pairs loop (strong / strongset made big enough): a GC step there would come at an
//    address-dependent point of the iteration order.
R"LUA(
local wk = setmetatable(newtab(8192), {__mode = 'k'})
local fins, strong, strongset, made = {}, newtab(0, 8192), newtab(8192), 0
local pr = newproxy(true)
local mt = getmetatable(pr)
mt.__gc = function(u) local id = wk[u] or -1 fins[id] = (fins[id] or 0) + 1 end
local keep = {}
for r = 1, 6 do
  for i = 1, 1000 do made = made + 1 local u = newproxy(pr) wk[u] = made if i % 5 == 0 then keep[#keep + 1] = u end end
  for j = 1, #keep, 2 do keep[j] = false end
  for s = 1, 300 do
    collectgarbage('step', 1)
    for u, id in pairs(wk) do
      if id % 53 == s % 53 and not strongset[u] then strong[#strong + 1] = u strongset[u] = true end
    end
  end
  p('sep_b(t)', r, #strong)
end
keep = nil
collectgarbage('collect') collectgarbage('collect')
local function tally()
  local total, once, more = 0, 0, 0
  for id, c in pairs(fins) do total = total + 1 if c == 1 then once = once + 1 else more = more + 1 end end
  return total, once, more
end
local valid = 0 for i = 1, #strong do if getmetatable(strong[i]) == mt and wk[strong[i]] then valid = valid + 1 end end
local live = 0 for _ in pairs(wk) do live = live + 1 end
p('sep_b', made, #strong, valid, live, tally())
strong, strongset = nil, nil
collectgarbage('collect') collectgarbage('collect')
live = 0 for _ in pairs(wk) do live = live + 1 end
p('sep_b_drop', live, tally())
)LUA",
// c. per-object metatables and envs, with and without __gc, replaced again and again (debug.setmetatable / setfenv, also
//    on dead userdata still reachable as weak keys): each finalizer sees its userdata's latest metatable and env
R"LUA(
local all, ver, seen, hasgc = setmetatable(newtab(8192), {__mode = 'k'}), {}, {}, {}
local function fin(u) local mt, e = getmetatable(u), debug.getfenv(u) seen[mt.id] = mt.ver .. ':' .. e.ver end
local function newmt(id, v) local m = {id = id, ver = v} if hasgc[id] then m.__gc = fin end return m end
local made, keep = 0, {}
for r = 1, 10 do
  for i = 1, 800 do
    made = made + 1
    local id = made
    hasgc[id] = id % 3 ~= 0
    ver[id] = 0
    local u = newproxy(false)
    debug.setmetatable(u, newmt(id, 0)) debug.setfenv(u, {ver = 0})
    all[u] = id
    if i % 4 == 0 then keep[#keep + 1] = u end
  end
  for j = 1, #keep, 3 do keep[j] = false end
  for s = 1, 200 do
    collectgarbage('step', 2)
    if s % 10 == 0 then
      for u, id in pairs(all) do
        if (id + s) % 7 == 0 and not seen[id] then
          local v = ver[id] + 1
          local m, e = newmt(id, v), {ver = v}   -- may run a GC step and finalizers: set nothing until they are made
          if not seen[id] then debug.setmetatable(u, m) debug.setfenv(u, e) ver[id] = v end
        end
      end
    end
  end
end
keep = nil
collectgarbage('collect') collectgarbage('collect') collectgarbage('collect')
local gcids, nf, good, bad = 0, 0, 0, 0
for id = 1, made do
  if hasgc[id] then gcids = gcids + 1 end
  if seen[id] then nf = nf + 1 if seen[id] == ver[id] .. ':' .. ver[id] then good = good + 1 else bad = bad + 1 end end
end
p('sep_c', made, gcids, nf, good, bad)
)LUA",
// c2. one shared metatable whose __gc comes and goes between steps: whether a dead userdata is finalized is decided by
//     atomic() (5.1), not later; no per-object tables, so the timing must match exactly
R"LUA(
local mt, fins, got, ids = {}, 0, {}, setmetatable(newtab(16384), {__mode = 'k'})
local function f(u) fins = fins + 1 got[#got + 1] = ids[u] or -1 end
local made, keep = 0, {}
for r = 1, 10 do
  for i = 1, 1500 do made = made + 1 local u = newproxy(false) debug.setmetatable(u, mt) ids[u] = made if i % 3 == 0 then keep[#keep + 1] = u end end
  for j = 1, #keep, 2 do keep[j] = false end
  for s = 1, 300 do
    collectgarbage('step', 1)
    if s % 7 == 0 then if mt.__gc then mt.__gc = nil else mt.__gc = f end end
  end
  p('sep_c2(t)', r, made, fins, hash(got))
end
mt.__gc = f
keep = nil
collectgarbage('collect') collectgarbage('collect')
p('sep_c2(t)', made, fins, hash(got))
)LUA",
// d. finalizers that create and drop userdata, one in 401 runs a full collect; full collects at varying points of the
//    incremental cycle (some during a sweep with separations pending)
R"LUA(
local fins, order, ids, made = 0, {}, setmetatable(newtab(32768), {__mode = 'k'}), 0
local pr = newproxy(true)
local function mk() made = made + 1 local u = newproxy(pr) ids[u] = made return u end
getmetatable(pr).__gc = function(u)
  fins = fins + 1
  local id = ids[u] or -1
  order[#order + 1] = id
  if id % 11 == 0 then local t = {} for k = 1, 3 do t[k] = mk() end end
  if id % 401 == 0 then collectgarbage('collect') end
end
local keep = {}
for r = 1, 8 do
  for i = 1, 2000 do local u = mk() if i % 3 == 0 then keep[#keep + 1] = u end end
  for j = 1, #keep, 2 do keep[j] = false end
  for s = 1, 200 do collectgarbage('step', 1) if s % 37 == r then collectgarbage('collect') end end
  p('sep_d(t)', r, made, fins, hash(order))
end
keep = nil
collectgarbage('collect') collectgarbage('collect')
p('sep_d(t)', made, fins, #order, hash(order))
)LUA",
// f. 112,000 userdata with __gc (gcfin-style) under a weak-key and a weak-value table, both hashed after every round
R"LUA(
local wk, wv, fin = setmetatable(newtab(131072), {__mode = 'k'}), setmetatable({}, {__mode = 'v'}), {}
local pr = newproxy(true)
getmetatable(pr).__gc = function(u) fin[#fin + 1] = wk[u] or -1 end
local keep = {}
for i = 1, 40000 do local u = newproxy(pr) wk[u] = i wv[i] = u if i % 3 == 0 then keep[#keep + 1] = u end end
for round = 1, 6 do
  for i = 1, 12000 do local id = 100000 * round + i local u = newproxy(pr) wk[u] = id wv[id] = u if i % 7 == 0 then keep[#keep + 1] = u end end
  if round % 2 == 0 then for j = 1, #keep, 5 do keep[j] = false end end
  for s = 1, 300 do collectgarbage('step', 4) end
  local nk, nv, hk = 0, 0, 0
  for u, id in pairs(wk) do nk = nk + 1 hk = (hk + id) % 2147483647 end
  for id in pairs(wv) do nv = nv + 1 end
  p('sep_f(t)', round, #fin, nk, nv, hk, hash(fin))
end
keep = nil
collectgarbage('collect') collectgarbage('collect')
p('sep_f(t)', #fin, hash(fin))
)LUA",
// g. finalizable userdata reachable only through another one's env (a -> b -> c, c -> z: a userdata without __gc that
//    has its own metatable): 5.1 separates the whole chain in the same cycle, in list order (c, b, a: newest first), and
//    z stays alive while c waits for its finalizer. Per-object tables (pins may live a cycle longer), so no timing lines:
//    the order is checked per chain (c, -c from c's view of z, b, a in a row)
R"LUA(
local fin, ids, made = {}, setmetatable(newtab(16384), {__mode = 'k'}), 0
local zs = setmetatable(newtab(8192), {__mode = 'k'})
local pr = newproxy(true)
getmetatable(pr).__gc = function(u) fin[#fin + 1] = ids[u] or -1 local e = debug.getfenv(u) if e.nxt and zs[e.nxt] then fin[#fin + 1] = -zs[e.nxt] end end
local function mk() made = made + 1 local u = newproxy(pr) ids[u] = made return u end
local keep = {}
for r = 1, 8 do
  for i = 1, 600 do
    local a, b, c = mk(), mk(), mk()
    local z = newproxy(false) debug.setmetatable(z, {k = made}) zs[z] = made
    debug.setfenv(c, {nxt = z}) debug.setfenv(b, {nxt = c}) debug.setfenv(a, {nxt = b})
    keep[#keep + 1] = a
  end
  for j = 1, #keep, 2 do keep[j] = false end
  for s = 1, 250 do collectgarbage('step', 2) end
end
keep = nil
collectgarbage('collect') collectgarbage('collect') collectgarbage('collect')
local chains, i = 0, 1
while i <= #fin - 3 do
  local x = fin[i]
  if x > 0 and x % 3 == 0 and fin[i + 1] == -x and fin[i + 2] == x - 1 and fin[i + 3] == x - 2 then chains = chains + 1 i = i + 4 else i = i + 1 end
end
local nz, sum = 0, 0 for _ in pairs(zs) do nz = nz + 1 end
for k = 1, #fin do sum = (sum + fin[k]) % 2147483647 end
p('sep_g', made, #fin, sum, chains, nz)
)LUA",
};
// e. lua_close at many points of a cycle (some in a sweep with separations pending): every finalizer runs, in 5.1's order
static const char* kSepClose = R"LUA(
local pr = newproxy(true)
ids = setmetatable(newtab(4096), {__mode = 'k'})
getmetatable(pr).__gc = function(u) rec(ids[u] or -1) end
keep = {}
for i = 1, 3000 do local u = newproxy(pr) ids[u] = i if i % 2 == 0 then keep[#keep + 1] = u end end
collectgarbage('collect') collectgarbage('collect')
for j = 1, #keep, 2 do keep[j] = false end
for i = 3001, 4000 do local u = newproxy(pr) ids[u] = i end
)LUA";
static std::vector<int> g_rec;
static int l_rec(lua_State* L) { size_t n; const char* s = p_lua_tolstring(L, 1, &n); g_rec.push_back(s ? atoi(s) : -2); return 0; }
// gcstate of L (5.1.5 x64 layout, same in both dlls: lua_State.l_G at +0x20, global_State.gcstate at +0x2A); 3 = GCSsweep
static int gcstate(lua_State* L) { uint64_t G = *(uint64_t*)((uint8_t*)L + 0x20); return *(uint8_t*)(G + 0x2A); }
// newtab(nhash [, narray]) = lua_createtable(L, narray, nhash)
static int l_newtab(lua_State* L) {
    const char* h = p_lua_tolstring(L, 1, nullptr); const char* a = p_lua_gettop(L) >= 2 ? p_lua_tolstring(L, 2, nullptr) : nullptr;
    p_lua_createtable(L, a ? atoi(a) : 0, h ? atoi(h) : 0); return 1;
}
static lua_State* sep_state() {
    lua_State* S = p_luaL_newstate(); p_luaL_openlibs(S);
    p_lua_pushcclosure(S, l_out, 0); p_lua_setfield(S, LUA_GLOBALSINDEX, "out");
    p_lua_pushcclosure(S, l_rec, 0); p_lua_setfield(S, LUA_GLOBALSINDEX, "rec");
    p_lua_pushcclosure(S, l_newtab, 0); p_lua_setfield(S, LUA_GLOBALSINDEX, "newtab");
    run_lua(S, kSepPrelude, "sepprelude");
    return S;
}

// [weakcards] GC 2a (lgc.c "weak-table cards", lua_gc_weakcards): weak tables of every mode receive new objects in their
// strong parts while the incremental mark runs (small steps between the writes), change mode through setmetatable
// (weak -> strong, strong -> weak, k -> v) and get finalizable userdata; afterwards every entry that must live is checked by
// value (a missed mark would free it: wrong sums, a crash or a checker line) and the weak parts' clearing is counted.
// Fresh state. Address-independent like the [sepsweep] battery: every table that gets object keys is made with room for
// all of its keys (newtab), so no rehash depends on where the allocator put a key (a hash collision decides when a full
// node part rehashes, and a rehash moves the GC pace, which decides what a mode change finds cleared: the first version
// differed between dll builds with the cards off). The heap line is the growth since the start ((t)).
static const char* kWeakCards = R"LUA(
collectgarbage('collect') collectgarbage('collect')
local heap0 = collectgarbage('count')
local N = 300
local wks, wvs, wkvs, keep, fins = newtab(0, N), newtab(0, N), newtab(0, N), newtab(0, 8192), 0
for i = 1, N do
  wks[i] = setmetatable(newtab(128), {__mode = 'k'})
  wvs[i] = setmetatable(newtab(128), {__mode = 'v'})
  wkvs[i] = setmetatable(newtab(128), {__mode = 'kv'})
end
local proto = newproxy(true)
getmetatable(proto).__gc = function() fins = fins + 1 end
local function obj(i) return {v = i} end
for round = 1, 6000 do
  local i = (round * 7919) % N + 1
  local k = obj(round)
  if round % 3 == 0 then keep[#keep + 1] = k end
  wks[i][k] = obj(round * 2)                          -- strong value under a weak key
  local v = obj(round * 3)
  if round % 5 == 0 then keep[#keep + 1] = v end
  wvs[i]['s' .. round] = v                            -- weak value under a strong string key
  wvs[i][round] = function() return round end         -- weak closure value
  wks[i][newproxy(proto)] = 'u' .. round              -- finalizable userdata as a weak key, strong string value
  wkvs[i][obj(round)] = obj(round)
  if round % 97 == 0 then
    local j = (round * 31) % N + 1
    setmetatable(wvs[j], nil)                         -- weak -> strong: all of it must live from now on
    setmetatable(wks[j], {__mode = 'v'})              -- k -> v
  end
  if round % 211 == 0 then
    local j = (round * 17) % N + 1
    setmetatable(wvs[j], {__mode = 'v'})              -- strong -> weak again
  end
  if round % 13 == 0 then wks[i][next(keep) and keep[1] or k] = obj(round * 5) end  -- overwrite under a kept key
  collectgarbage('step', 1)
end
collectgarbage('collect') collectgarbage('collect')
local nk, nv, nkv, chk = 0, 0, 0, 0
for i = 1, N do
  for k, v in pairs(wks[i]) do
    nk = nk + 1
    if type(v) == 'table' then chk = chk + v.v elseif type(v) == 'string' then chk = chk + #v end
    if type(k) == 'table' then chk = chk + k.v end
  end
  for k, v in pairs(wvs[i]) do
    nv = nv + 1
    if type(v) == 'table' then chk = chk + v.v elseif type(v) == 'function' then chk = chk + v() end
  end
  for k, v in pairs(wkvs[i]) do nkv = nkv + 1 end
end
p('wkc(t)', nk, nv, nkv, chk % 1000003, fins, #keep)   -- what a mode change found cleared: GC timing (exact in every incremental config)
p('wkc_heap(t)', math.floor((collectgarbage('count') - heap0) * 1024 + 0.5))
)LUA";

static const char* kBench = R"LUA(
local t0 = os.clock()
local function fib(n) if n < 2 then return n end return fib(n-1) + fib(n-2) end
local r = fib(27)
local t1 = os.clock()
local s = {} for i = 1, 200000 do s[#s+1] = tostring(i) .. 'x' end local str = table.concat(s)
local t2 = os.clock()
local a = {} for i = 1, 200000 do a[i] = (i * 7919) % 100003 end table.sort(a)
local t3 = os.clock()
local V = {} V.__index = V function V.new(x, y) return setmetatable({x = x, y = y}, V) end function V:add(o) return V.new(self.x + o.x, self.y + o.y) end
local acc = V.new(0, 0) for i = 1, 300000 do acc = acc:add(V.new(i, -i)) end
local t4 = os.clock()
local h = {} for i = 1, 200000 do h['key' .. (i % 5000)] = (h['key' .. (i % 5000)] or 0) + i end
local t5 = os.clock()
out(string.format('bench fib27 %.3f  strings %.3f  sort %.3f  objects %.3f  hash %.3f  total %.3f', t1-t0, t2-t1, t3-t2, t4-t3, t5-t4, t5-t0))
)LUA";

static uint64_t g_hash;
static int dump_writer(lua_State*, const void* p, size_t sz, void*) {
    const uint8_t* b = (const uint8_t*)p;
    for (size_t i = 0; i < sz; i++) { g_hash ^= b[i]; g_hash *= 0x100000001B3ull; }
    return 0;
}
static void list_lua(const std::wstring& dir, std::vector<std::wstring>& out) {
    WIN32_FIND_DATAW fd; HANDLE h = FindFirstFileW((dir + L"\\*").c_str(), &fd);
    if (h == INVALID_HANDLE_VALUE) return;
    do {
        std::wstring n = fd.cFileName;
        if (n == L"." || n == L"..") continue;
        std::wstring p = dir + L"\\" + n;
        if (fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) list_lua(p, out);
        else if (n.size() > 4 && _wcsicmp(n.c_str() + n.size() - 4, L".lua") == 0) out.push_back(p);
    } while (FindNextFileW(h, &fd));
    FindClose(h);
}

int wmain(int argc, wchar_t** argv) {
    if (argc < 3) { printf("usage: lua_difftest <lua dll> <reference lua dir> [bench]\n"); return 2; }
    SetErrorMode(SEM_FAILCRITICALERRORS | SEM_NOGPFAULTERRORBOX);   // a crash (self-tests) ends the run, no dialog
    g_dll = LoadLibraryW(argv[1]);
    if (!g_dll) { printf("cannot load %ls (%lu)\n", argv[1], GetLastError()); return 2; }
    bool ok = true;
    R(luaL_newstate) R(luaL_openlibs) R(luaL_loadbuffer) R(lua_pcall) R(lua_tolstring) R(lua_settop) R(lua_gettop) R(lua_close) R(lua_dump)
    R(lua_gc) R(lua_setalloc2f) R(lua_getalloc2f) R(lua_setGChook) R(lua_pushcclosure) R(lua_setfield) R(lua_call) R(lua_pushvalue) R(lua_type)
    R(lua_pushstring) R(lua_getallocf) R(lua_objlen) R(luaL_ref) R(luaL_unref) R(lua_rawgeti)
    R(lua_rawset) R(lua_next) R(lua_getfield) R(lua_replace) R(lua_createtable)
    R(lua_tointeger) R(lua_pushinteger) R(lua_checkstack) R(lua_newthread) R(lua_xmove)
    if (!ok) return 2;

    // [radiant] GC gate, second allocator, GC hook
    lua_State* L = p_luaL_newstate();
    // our dll's fast paths: ON for the whole battery (the point is to compare them with the original), unless the
    // environment variable RADIANT_LUA_FASTPATHS (read by the dll at lua_newstate) chose a mask; stderr only
    g_fpset = (fpset_t)GetProcAddress(g_dll, "radiant_fastpaths_set");
    char fpenv[16];
    if (g_fpset && !GetEnvironmentVariableA("RADIANT_LUA_FASTPATHS", fpenv, sizeof(fpenv))) g_fpset(7);
    if (g_fpset) fprintf(stderr, "[fastpaths] mask %d for the battery\n", g_fpset(-1));
    g_mainL = L;
    g_orig = (void* (*)(void*, void*, size_t, size_t))p_lua_getallocf(L, &g_ud);
    printf("[radiant]\n");
    printf("alloc2 before set: %s\n", p_lua_getalloc2f(L, nullptr) ? "set" : "null");
    p_lua_setalloc2f(L, alloc2, g_ud);
    void* ud2 = nullptr; lua_Alloc2 got = p_lua_getalloc2f(L, &ud2);
    printf("alloc2 after set: %s, ud %s\n", got == alloc2 ? "ours" : "other", ud2 == g_ud ? "same" : "different");
    p_luaL_openlibs(L);
    printf("alloc2 used: %s, all calls carry L: %s, foreign ud: %lld\n", g_a2Calls > 0 ? "yes" : "no", g_a2Calls == g_a2WithL ? "yes" : "no", g_a2Foreign);
    p_lua_setGChook(L, gchook);
    printf("gc gate: close -> %d\n", p_lua_gc(L, 8, 1));
    printf("gc gate: step while closed -> %d\n", p_lua_gc(L, 5, 5));
    long long hb0 = g_hookBegin;
    run_lua(L, "local t = {} for i = 1, 20000 do t[i] = {i} end", "alloc_gate_closed");
    printf("gc hook calls while closed: %lld\n", g_hookBegin - hb0);
    printf("gc gate: open -> %d\n", p_lua_gc(L, 8, 0));
    hb0 = g_hookBegin;
    int stepres = p_lua_gc(L, 5, 1000);
    printf("gc step while open -> %d, hook begin %s end %s balanced %s bad %lld\n", stepres, g_hookBegin > hb0 ? "yes" : "no",
           g_hookEnd > 0 ? "yes" : "no", g_hookBegin == g_hookEnd ? "yes" : "no", g_hookBad);
    printf("gc invalid op 9 -> %d, count kb > 0: %s\n", p_lua_gc(L, 9, 0), p_lua_gc(L, 3, 0) > 0 ? "yes" : "no");
    p_lua_setGChook(L, nullptr);

    // [behaviour]
    p_lua_pushcclosure(L, l_out, 0); p_lua_setfield(L, LUA_GLOBALSINDEX, "out");
    p_lua_pushcclosure(L, l_ccall, 0); p_lua_setfield(L, LUA_GLOBALSINDEX, "ccall");
    printf("[behaviour]\n");
    g_out.clear(); run_lua(L, kBattery, "battery"); fputs(g_out.c_str(), stdout);
    // [gentorture] right after the battery (before [fastpaths]): its registry / minor-mode phases (t12-t16) and the
    // generational self-tests 3 / 7 (run_matrix.ps1) were validated on the heap the battery leaves; with the fast-path
    // chunks first, self-test 7 (registry array growth in minor mode) no longer saw its case
    p_lua_pushcclosure(L, l_rref, 0); p_lua_setfield(L, LUA_GLOBALSINDEX, "rref");
    p_lua_pushcclosure(L, l_runref, 0); p_lua_setfield(L, LUA_GLOBALSINDEX, "runref");
    p_lua_pushcclosure(L, l_rget, 0); p_lua_setfield(L, LUA_GLOBALSINDEX, "rget");
    p_lua_pushcclosure(L, l_rset, 0); p_lua_setfield(L, LUA_GLOBALSINDEX, "rset");
    p_lua_pushcclosure(L, l_rrawset, 0); p_lua_setfield(L, LUA_GLOBALSINDEX, "rrawset");
    p_lua_pushcclosure(L, l_rgetk, 0); p_lua_setfield(L, LUA_GLOBALSINDEX, "rgetk");
    p_lua_pushcclosure(L, l_rnext, 0); p_lua_setfield(L, LUA_GLOBALSINDEX, "rnext");
    p_lua_pushcclosure(L, l_cbox, 0); p_lua_setfield(L, LUA_GLOBALSINDEX, "cbox");
    printf("[gentorture]\n");
    g_out.clear(); run_lua(L, kGenTorture, "gentorture"); fputs(g_out.c_str(), stdout);
    p_lua_pushcclosure(L, l_fpset, 0); p_lua_setfield(L, LUA_GLOBALSINDEX, "fpset");
    printf("[fastpaths]\n");
    g_out.clear(); run_lua(L, kFastNext, "fastnext"); fputs(g_out.c_str(), stdout);
    p_lua_pushcclosure(L, l_cmulti, 0); p_lua_setfield(L, LUA_GLOBALSINDEX, "cmulti");
    p_lua_pushcclosure(L, l_cgrow, 0); p_lua_setfield(L, LUA_GLOBALSINDEX, "cgrow");
    p_lua_pushcclosure(L, l_cthread, 0); p_lua_setfield(L, LUA_GLOBALSINDEX, "cthread");
    g_out.clear(); run_lua(L, kFastCall, "fastcall"); fputs(g_out.c_str(), stdout);
    g_out.clear(); run_lua(L, kFastNum, "fastnum"); fputs(g_out.c_str(), stdout);
    g_out.clear(); run_lua(L, kCrtTies, "crtties"); fputs(g_out.c_str(), stdout);

    // [sepsweep] item 21: each chunk in a fresh state (14 states: with L, 15 of the 16 radiant_gcphases slots)
    printf("[sepsweep]\n");
    for (size_t i = 0; i < sizeof(kSepChunks) / sizeof(kSepChunks[0]); i++) {
        lua_State* S = sep_state();
        char nm[32]; sprintf_s(nm, "sepsweep_%zu", i);
        g_out.clear(); run_lua(S, kSepChunks[i], nm); fputs(g_out.c_str(), stdout);
        p_lua_close(S);
    }
    // e. lua_close right after the setup (k 0), at the first sweep step (k 1), k - 1 steps later (the sweep takes ~5 steps)
    static const int kCloseAt[] = { 0, 1, 2, 3, 4, 5, 7 };
    for (int k : kCloseAt) {
        lua_State* S = sep_state();
        g_rec.clear(); g_out.clear(); run_lua(S, kSepClose, "sepclose"); fputs(g_out.c_str(), stdout);
        int steps = 0;
        if (k > 0) {
            while (gcstate(S) != 3 && steps < 100000) { p_lua_gc(S, 5, 0); steps++; }
            for (int j = 1; j < k && gcstate(S) == 3; j++) { p_lua_gc(S, 5, 0); steps++; }
        }
        int st = gcstate(S); size_t before = g_rec.size();
        p_lua_close(S);
        uint64_t h = 0xCBF29CE484222325ull;
        for (int v : g_rec) { h ^= (uint32_t)v; h *= 0x100000001B3ull; }
        printf("sep_e(t)\t%d\tsteps %d\tstate %d\tfinalized before close %zu\ttotal %zu\torder %016llx\n", k, steps, st, before, g_rec.size(),
               (unsigned long long)h);
    }
    // [weakcards] GC 2a: fresh state
    printf("[weakcards]\n");
    {
        lua_State* S = sep_state();
        g_out.clear(); run_lua(S, kWeakCards, "weakcards"); fputs(g_out.c_str(), stdout);
        p_lua_close(S);
    }

    // [bytecode]
    printf("[bytecode]\n");
    std::vector<std::wstring> files; list_lua(argv[2], files);
    std::sort(files.begin(), files.end());
    size_t base = wcslen(argv[2]) + 1, nOk = 0, nErr = 0;
    uint64_t all = 0xCBF29CE484222325ull;
    for (const std::wstring& f : files) {
        HANDLE h = CreateFileW(f.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING, 0, nullptr);
        if (h == INVALID_HANDLE_VALUE) continue;
        DWORD sz = GetFileSize(h, nullptr); std::string data(sz, '\0'); DWORD rd = 0;
        ReadFile(h, &data[0], sz, &rd, nullptr); CloseHandle(h);
        char rel[1024]; WideCharToMultiByte(CP_UTF8, 0, f.c_str() + base, -1, rel, sizeof(rel), nullptr, nullptr);
        std::string chunk = std::string("@") + rel;
        if (p_luaL_loadbuffer(L, data.data(), rd, chunk.c_str())) {
            const char* m = p_lua_tolstring(L, -1, nullptr);
            printf("%s\tERR %s\n", rel, m ? m : "?"); nErr++;
        } else {
            g_hash = 0xCBF29CE484222325ull; p_lua_dump(L, dump_writer, nullptr);
            printf("%s\t%016llx\n", rel, (unsigned long long)g_hash); nOk++;
            all ^= g_hash; all *= 0x100000001B3ull;
        }
        p_lua_settop(L, 0);
    }
    printf("[summary] files %zu compiled %zu errors %zu combined %016llx\n", files.size(), nOk, nErr, (unsigned long long)all);

    if (argc > 3) {                                         // [bench] (stderr: not part of the diff)
        g_out.clear(); run_lua(L, kBench, "bench"); fputs(g_out.c_str(), stderr);
        // probe self-test (stderr only): a table older than 1 s written again -> lifetime probe "touched big table" path
        g_out.clear();
        run_lua(L, "local t = {} for i = 1, 5000 do t['key' .. i] = i end\n"
                   "local c = os.clock() while os.clock() - c < 1.3 do end\n"
                   "for i = 1, 100 do t['key' .. i] = {} end\n"
                   "out('touchtest done')\n", "touchtest");
        fputs(g_out.c_str(), stderr);
    }
    p_lua_close(L);
    // [gcstats] source builds only (extra export radiant_gcstats, src\lradiant_stats.c); stderr, not part of the diff.
    struct GcSlot { const void* g; unsigned long tid, closed; unsigned long long n, ticks, maxticks, hist[8];
                    unsigned long long kn[4], kticks[4], kmax[4], khist[4][8]; unsigned gckind, pad;
                    unsigned long long totalbytes, genbase, genpromoted;
                    unsigned long long yph[6], yswept, yfreed, ytrig_idle, ytrig_alloc, ytouched, ytouchedslots, ythreads, ycards,
                                       yregtouched, yyoungbytes;
                    unsigned long long yreghash, yregslots, ytmupending, ytmumax, yfinalized, yfinticks, yregresizes;  // version 4
                    unsigned long long peakbytes, genenter, genleave; };  // version 5 (the player's switch)
    struct GcStats { unsigned version, flags; long long qpf; unsigned long long dropped; GcSlot slot[16]; };
    struct GcStatsHead { unsigned version, flags; };
    auto gsx = (const GcStatsHead* (*)())GetProcAddress(g_dll, "radiant_gcstats");
    if (gsx && gsx()->version < 5)  // older dlls: a shorter slot (no per-slot lines here)
        fprintf(stderr, "[gcstats] version %u flags %u: slot layout older than 5, not printed\n", gsx()->version, gsx()->flags);
    else if (auto gs = (const GcStats* (*)())GetProcAddress(g_dll, "radiant_gcstats")) {
        const GcStats* s = gs();
        fprintf(stderr, "[gcstats] version %u flags %u (prefetch %s) dropped %llu\n", s->version, s->flags, (s->flags & 1) ? "on" : "off", s->dropped);
        for (int i = 0; i < 16; i++) if (s->slot[i].g)
            fprintf(stderr, "[gcstats] slot %d closed %lu: atomic %llu, avg %.3f ms, max %.3f ms, hist %llu %llu %llu %llu %llu %llu %llu %llu\n", i, s->slot[i].closed,
                    s->slot[i].n, s->slot[i].n ? s->slot[i].ticks * 1000.0 / s->qpf / s->slot[i].n : 0.0, s->qpf ? s->slot[i].maxticks * 1000.0 / s->qpf : 0.0,
                    s->slot[i].hist[0], s->slot[i].hist[1], s->slot[i].hist[2], s->slot[i].hist[3], s->slot[i].hist[4], s->slot[i].hist[5], s->slot[i].hist[6], s->slot[i].hist[7]);
        if (s->version >= 2) for (int i = 0; i < 16; i++) if (s->slot[i].g)
            fprintf(stderr, "[gcstats] slot %d pauses by kind: atomic %llu, young %llu (max %.3f ms), sweep-to-old %llu (max %.3f ms), enter-gen %llu\n", i,
                    s->slot[i].kn[0], s->slot[i].kn[1], s->qpf ? s->slot[i].kmax[1] * 1000.0 / s->qpf : 0.0,
                    s->slot[i].kn[2], s->qpf ? s->slot[i].kmax[2] * 1000.0 / s->qpf : 0.0, s->slot[i].kn[3]);
        if (s->version >= 4) for (int i = 0; i < 16; i++) if (s->slot[i].g && s->slot[i].kn[1])
            fprintf(stderr, "[gcstats] slot %d registry: hash re-marked in %llu young collections, %llu slots re-marked, fully "
                    "touched in %llu of %llu, %llu resizes; finalizers: %llu run, waiting %llu (most %llu)\n", i, s->slot[i].yreghash,
                    s->slot[i].yregslots, s->slot[i].yregtouched, s->slot[i].kn[1], s->slot[i].yregresizes, s->slot[i].yfinalized,
                    s->slot[i].ytmupending, s->slot[i].ytmumax);
        for (int i = 0; i < 16; i++) if (s->slot[i].g)
            fprintf(stderr, "[gcstats] slot %d switch: entered gen %llu, left gen %llu, heap peak %.1f MB\n", i,
                    s->slot[i].genenter, s->slot[i].genleave, s->slot[i].peakbytes / 1048576.0);
    } else fprintf(stderr, "[gcstats] no radiant_gcstats export (original dll)\n");
    // [gcphases] item 21 (export radiant_gcphases, src\lradiant_stats.c RadiantGCPhaseSlot); stderr, not part of the diff
    struct PhSlot { const void* g; unsigned long tid, closed; unsigned long long n, ticks, ph[10], phmax[10], udwalked, sepatomic, sepsweep,
                    weaktables, weakslots, gathreads, gatables, cardslots, pins, pinswhite, sepcycles, fb_off, fb_lazy, fb_pins,
                    verifycycles, verifymismatch, verifyunpinned, anomalies; };
    struct PhStats { unsigned version, flags; long long qpf; unsigned long long dropped; PhSlot slot[16]; };
    if (auto gp = (const PhStats* (*)())GetProcAddress(g_dll, "radiant_gcphases")) {
        const PhStats* s = gp();
        fprintf(stderr, "[gcphases] version %u flags %u dropped %llu\n", s->version, s->flags, s->dropped);
        for (int i = 0; i < 16; i++) if (s->slot[i].g && s->slot[i].n && s->qpf) {
            const PhSlot& z = s->slot[i]; double f = 1000.0 / s->qpf;
            fprintf(stderr, "[gcphases] slot %d: %llu atomic, %.3f ms total; ms remark %.3f prop %.3f weak %.3f grayagain %.3f separate %.3f "
                    "marktmu %.3f propafter %.3f pins %.3f clear %.3f rest %.3f\n", i, z.n, z.ticks * f, z.ph[0] * f, z.ph[1] * f, z.ph[2] * f,
                    z.ph[3] * f, z.ph[4] * f, z.ph[5] * f, z.ph[6] * f, z.ph[7] * f, z.ph[8] * f, z.ph[9] * f);
            fprintf(stderr, "[gcphases] slot %d: udata walked %llu, separated atomic %llu sweep %llu; weak %llu tables %llu slots; grayagain %llu "
                    "threads %llu other; cards %llu slots; pins %llu white %llu; cycles sep %llu off %llu lazy %llu nopins %llu; verify %llu "
                    "mismatch %llu unpinned %llu; anomalies %llu\n", i, z.udwalked, z.sepatomic, z.sepsweep, z.weaktables, z.weakslots,
                    z.gathreads, z.gatables, z.cardslots, z.pins, z.pinswhite, z.sepcycles, z.fb_off, z.fb_lazy, z.fb_pins, z.verifycycles,
                    z.verifymismatch, z.verifyunpinned, z.anomalies);
        }
    } else fprintf(stderr, "[gcphases] no radiant_gcphases export\n");
    // [gcweak] GC 2a weak-table cards (export radiant_gcweak, src\lradiant_stats.c RadiantGCWeakSlot); stderr, not part of the
    // diff. Summed over the states: run_matrix.ps1 reads the "missed" count (verify mode: 0, the WKBREAK self-test: > 0).
    struct WkSlot { const void* g; unsigned long tid, closed; unsigned long long cycles, listed, retraversed, allcycles, verifycycles,
                    verified, missed; };
    struct WkStats { unsigned version, reserved; unsigned long long dropped; WkSlot slot[16]; };
    if (auto gw = (const WkStats* (*)())GetProcAddress(g_dll, "radiant_gcweak")) {
        const WkStats* s = gw();
        unsigned long long c = 0, l = 0, r = 0, a = 0, vc = 0, vd = 0, m = 0;
        for (int i = 0; i < 16; i++) if (s->slot[i].g) {
            const WkSlot& z = s->slot[i];
            c += z.cycles; l += z.listed; r += z.retraversed; a += z.allcycles; vc += z.verifycycles; vd += z.verified; m += z.missed;
        }
        fprintf(stderr, "[gcweak] version %u: marks %llu, weak tables linked %llu, traversed again %llu, array-full marks %llu; "
                "verify marks %llu, checked %llu, missed %llu\n", s->version, c, l, r, a, vc, vd, m);
    } else fprintf(stderr, "[gcweak] no radiant_gcweak export\n");
    // [fastpaths] counters (src\lradiant_fast.c RadiantFastStats, version 1); stderr, not part of the diff
    struct FpSlot { const void* g; unsigned long tid, closed; unsigned long long next_fast, next_slow, tfor_other, next_hit, next_miss,
                    ccall_fast, ccall_slow, n2s_fast, n2s_slow, pad[5]; };
    struct FpStats { unsigned version, built, enabled, pad0; unsigned long long dropped; unsigned char pad1[40]; FpSlot slot[16]; FpSlot overflow; };
    if (auto fs = (const FpStats* (*)())GetProcAddress(g_dll, "radiant_fastpaths")) {
        const FpStats* s = fs();
        fprintf(stderr, "[fastpaths] version %u built %u enabled %u dropped %llu\n", s->version, s->built, s->enabled, s->dropped);
        for (int i = 0; i < 16; i++) if (s->slot[i].g) {
            const FpSlot& z = s->slot[i];
            fprintf(stderr, "[fastpaths] slot %d closed %lu: next inline %llu stock %llu, other iterators %llu, last-key hits %llu misses %llu; "
                    "C calls fast %llu stock %llu; num2str fast %llu sprintf %llu\n", i, z.closed, z.next_fast, z.next_slow, z.tfor_other,
                    z.next_hit, z.next_miss, z.ccall_fast, z.ccall_slow, z.n2s_fast, z.n2s_slow);
        }
    } else fprintf(stderr, "[fastpaths] no radiant_fastpaths export\n");
    // [gclife] lifetime-probe builds only (RADIANT_LUA_GCLIFE); layout = src\lradiant_stats.c RadiantLifeSlot.
    struct LifeSlot { const void* g; unsigned long tid, closed; unsigned long long births[8], deaths[8], sbirths[8], sdeaths[8], hist[8][12],
                      allocs, allocbytes, freebytes, mapfull, maplive;
                      unsigned long long first_alive[8][12], first_dead[8][12], all_alive[8][12], all_dead[8][12], atomics, scan_us;
                      unsigned long long tw_writes, tw_writes_old, tw_epochs, tw_tables, tw_slots, tw_max_tables, tw_max_slots, tw_hist[6],
                                         tw_cur_epoch, tw_cur_tables, tw_cur_slots;
                      unsigned long long tw_bn[6], tw_bslots[6];
                      struct { const void* t; unsigned long long slots, epochs; char desc[232]; } top[16]; void* map; };
    struct LifeStats { unsigned version, shift; long long qpf; LifeSlot slot[16]; };
    if (auto gl = (const LifeStats* (*)())GetProcAddress(g_dll, "radiant_gclife")) {
        const LifeStats* s = gl();
        if (!s) fprintf(stderr, "[gclife] not a probe build\n");
        else for (int i = 0; i < 16; i++) if (s->slot[i].g) {
            const LifeSlot& z = s->slot[i];
            static const char* tn[8] = { "string", "table", "closure", "udata", "thread", "proto", "upval", "other" };
            fprintf(stderr, "[gclife] slot %d closed %lu: allocs %llu, alloc %.1f MB, freed %.1f MB, sampled live %llu, map full %llu\n",
                    i, z.closed, z.allocs, z.allocbytes / 1048576.0, z.freebytes / 1048576.0, z.maplive, z.mapfull);
            for (int t = 0; t < 8; t++) if (z.births[t] || z.deaths[t]) {
                fprintf(stderr, "[gclife]   %-7s births %llu deaths %llu sampled %llu/%llu hist", tn[t], z.births[t], z.deaths[t], z.sbirths[t], z.sdeaths[t]);
                for (int b = 0; b < 12; b++) fprintf(stderr, " %llu", z.hist[t][b]);
                fprintf(stderr, " | 1st atomic alive/dead");
                for (int b = 0; b < 6; b++) fprintf(stderr, " %llu/%llu", z.first_alive[t][b], z.first_dead[t][b]);
                fprintf(stderr, "\n");
            }
            fprintf(stderr, "[gclife]   atomic scans %llu, %.3f ms avg; table stores %llu (old %llu), touched epochs %llu, max %llu tables / %llu slots\n",
                    z.atomics, z.atomics ? z.scan_us / 1000.0 / z.atomics : 0.0, z.tw_writes, z.tw_writes_old, z.tw_epochs, z.tw_max_tables, z.tw_max_slots);
            for (int k = 0; k < 16; k++)
                if (z.top[k].t) fprintf(stderr, "[gclife]   big touched table: %llu slots, %llu epochs: %s\n", z.top[k].slots, z.top[k].epochs, z.top[k].desc);
        }
    }
    return 0;
}
