// ai_rp_test.cpp - offline test of the hook's ai_rp code (native\hook\ai_fast.h) against a Lua reference of the
// engine's _radiant_ai_replace_placeholders (0x1810BD290 / 0x1810BD720, docs\ai_cost.md). Random nested argument
// tables with placeholders (C __eval, registry metatable "Placeholder"), class-like tables (__type), tables whose
// __type lookup runs a logging __index, foreign userdata, INVALID results and __eval errors.
// Checked per case: same result (deep, iteration order included), same sequence of __eval / __type side effects,
// same error / no-error outcome; plus the verify mode's own comparison (must report 0 mismatches).
// Usage: ai_rp_test.exe <lua-5.1.5.dll> [cases]
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <cstdio>
#include <cstdint>
#include <cstdlib>

static void logf(const char* fmt, ...) { (void)fmt; }
struct Site { uint32_t rva; uint8_t expect[16]; uint8_t stolen; const char* name; };
static void* install_hook(uint8_t*, const uint8_t*, size_t, void*, const char*, void** = nullptr) { return nullptr; }
#include "../hook/ai_fast.h"

typedef lua_State* (*newstate_t)();
typedef void (*openlibs_t)(lua_State*);
typedef int (*dostring_t)(lua_State*, const char*);
typedef int (*loadstring_t)(lua_State*, const char*);
typedef int (*pcall_t)(lua_State*, int, int, int);
typedef const char* (*tolstring_t)(lua_State*, int, size_t*);
typedef void (*pushcclosure_t)(lua_State*, int (*)(lua_State*), int);
typedef void (*setfield_t)(lua_State*, int, const char*);
typedef void* (*newuserdata_t)(lua_State*, size_t);
typedef int (*newmetatable_t)(lua_State*, const char*);
typedef int (*setmetatable_t)(lua_State*, int);
typedef double (*tonumber_t)(lua_State*, int);
typedef void (*pushnumber_t)(lua_State*, double);
typedef int (*error_t)(lua_State*, const char*, ...);
typedef void (*getfenv_t)(lua_State*, int);
typedef int (*setfenv_t)(lua_State*, int);
typedef void (*rawgeti_t)(lua_State*, int, int);
typedef void (*rawseti_t)(lua_State*, int, int);
typedef size_t (*objlen_t)(lua_State*, int);
typedef void (*pushstring_t)(lua_State*, const char*);

static HMODULE g_lua;
#define F(t, n) static t n;
F(newstate_t, luaL_newstate) F(openlibs_t, luaL_openlibs) F(loadstring_t, luaL_loadstring) F(pcall_t, lua_pcall)
F(tolstring_t, lua_tolstring) F(pushcclosure_t, lua_pushcclosure) F(setfield_t, lua_setfield) F(newuserdata_t, lua_newuserdata)
F(newmetatable_t, luaL_newmetatable) F(setmetatable_t, lua_setmetatable) F(tonumber_t, lua_tonumber) F(pushnumber_t, lua_pushnumber)
F(error_t, luaL_error) F(getfenv_t, lua_getfenv) F(setfenv_t, lua_setfenv) F(rawgeti_t, lua_rawgeti) F(rawseti_t, lua_rawseti)
F(objlen_t, lua_objlen) F(pushstring_t, lua_pushstring)
#undef F

// placeholder userdata: { int id }. __eval(ph, ca): logs "E<id>" into global evlog; id < 0 -> error;
// otherwise returns fenv(ca)[id], or the INVALID global when that is nil.
static int ph_eval(lua_State* L) {
    int id = *(int*)aif::touserdata(L, 1);
    aif::getfield(L, aif::GLOBALS, "evlog");
    size_t n = lua_objlen(L, -1);
    char buf[32]; sprintf_s(buf, "E%d", id);
    lua_pushstring(L, buf);
    lua_rawseti(L, -2, (int)n + 1);
    aif::settop(L, -2);
    if (id < 0) return luaL_error(L, "eval error %d", id);
    static double counter = 0;                        // impure placeholders (like ai.CALL(rng.get_int) / make_*_fn):
    if (id == 21) { counter += 1; lua_pushnumber(L, counter); return 1; }          // a new number every evaluation
    if (id == 22) { lua_pushcclosure(L, ph_eval, 0); return 1; }                   // a new function every evaluation
    lua_getfenv(L, 2);                                // think outputs live in the compound action's environment
    lua_rawgeti(L, -1, id);
    if (aif::type(L, -1) == aif::T_NIL) { aif::settop(L, -3); aif::getfield(L, aif::GLOBALS, "_radiant_ai_INVALID_PLACEHOLDER"); }
    return 1;
}
static int make_ph(lua_State* L) {
    int id = (int)lua_tonumber(L, 1);
    int* p = (int*)lua_newuserdata(L, sizeof(int)); *p = id;
    aif::getfield(L, aif::REGISTRY, "Placeholder");
    lua_setmetatable(L, -2);
    return 1;
}
static int make_ca(lua_State* L) {                    // make_ca(outputs_table) -> userdata with metatable "CA"
    lua_newuserdata(L, 8);
    aif::getfield(L, aif::REGISTRY, "CA");
    lua_setmetatable(L, -2);
    aif::pushvalue(L, 1);
    lua_setfenv(L, -2);
    return 1;
}
static int ref_call(lua_State* L) {                   // "engine" path for the hook: the Lua reference implementation
    aif::getfield(L, aif::GLOBALS, "ref_replace");
    aif::pushvalue(L, 1);
    aif::pushvalue(L, 2);
    if (lua_pcall(L, 2, 1, 0) != 0) return luaL_error(L, "%s", lua_tolstring(L, -1, nullptr));
    return 1;
}
static int test_pcall(lua_State* L, int nargs, int nres) { return lua_pcall(L, nargs, nres, 0); }
static int set_mode(lua_State* L) { aif::rpMode = (int)lua_tonumber(L, 1); return 0; }
static int get_stats(lua_State* L) {
    lua_pushnumber(L, (double)aif::sMismatch); lua_pushnumber(L, (double)aif::sVerified); lua_pushnumber(L, (double)aif::sFast);
    lua_pushnumber(L, (double)aif::sUdNotEqual); lua_pushnumber(L, (double)aif::sImpure); lua_pushnumber(L, (double)aif::sNan);
    return 6;
}

static const char* kScript = R"LUA(
local CASES = tonumber(arg_cases)
local INVALID = _radiant_ai_INVALID_PLACEHOLDER
local PH_MT = debug.getregistry().Placeholder

ref_bug = nil                                          -- planted bugs for the verify self-check: 'value' / 'order'
function ref_replace(ca, args)                         -- engine semantics (0x1810BD720), in Lua
   local res = {}
   if ref_bug == 'order' then                           -- same content, keys inserted in reverse order
      local ks = {}
      for k in next, args do ks[#ks + 1] = k end
      local copy = {}
      for i = #ks, 1, -1 do copy[ks[i]] = args[ks[i]] end
      args = copy
   end
   for k, v in next, args do
      if ref_bug == 'value' and type(v) == 'string' then v = v .. 'x' end
      if type(v) == 'userdata' and rawequal(debug.getmetatable(v), PH_MT) then
         local r = v.__eval(v, ca)
         if r == INVALID then error('placeholder failed to return a value') end
         res[k] = r
      elseif type(v) == 'table' then
         if v.__type == nil then res[k] = ref_replace(ca, v) else res[k] = v end
      else
         res[k] = v
      end
   end
   return res
end

local seed = 12345
local function rnd(n) seed = (seed * 1103515245 + 12345) % 2147483648; return (math.floor(seed / 65536) % n) + 1 end

local foreign = newproxy(true)
local logging_mt = { __index = function(t, k) evlog[#evlog + 1] = 'T' .. tostring(rawget(t, '_n')); return nil end }
local class_mt = { __index = { __type = 'instance' } }
local outputs = {}
for i = 1, 20 do outputs[i] = (i % 3 == 0) and { i } or i * 10 end
outputs[7] = nil                                       -- id 7 evaluates to INVALID
outputs[23] = 0/0                                      -- id 23 evaluates to NaN (pure)
local tn = 0

local function gen(depth, allow_bad, impure)
   local t = {}
   local n = rnd(7) - 1
   for i = 1, n do
      local key = (rnd(2) == 1) and ('k' .. rnd(12)) or rnd(9)
      local r = rnd(15)
      local v
      if r <= 4 then
         local id = rnd(20)
         if not allow_bad and id == 7 then id = 8 end              -- 7 evaluates to INVALID
         if allow_bad and rnd(40) == 1 then id = (rnd(2) == 1) and 7 or -1 end   -- -1 raises in __eval
         if rnd(15) == 1 then id = 23 end                           -- NaN
         if impure and rnd(4) == 1 then id = 20 + rnd(2) end        -- 21 / 22: not pure (verify-only cases)
         v = make_ph(id)
      elseif r == 15 then v = 0/0                                   -- NaN copied from the template
      elseif r == 5 then v = 'str' .. rnd(5)
      elseif r == 6 then v = rnd(100)
      elseif r == 7 then v = (rnd(2) == 1)
      elseif r == 8 then v = foreign
      elseif r == 9 then v = setmetatable({ x = rnd(5) }, class_mt)
      elseif r == 10 then tn = tn + 1; v = setmetatable({ _n = tn }, logging_mt)
      elseif depth < 3 then v = gen(depth + 1, allow_bad, impure)
      else v = rnd(3) end
      t[key] = v
   end
   return t
end

local function deep_eq(a, b)
   if rawequal(a, b) then return true end
   if a ~= a and b ~= b then return true end            -- NaN
   if type(a) ~= 'table' or type(b) ~= 'table' then return false end
   local ka, kb = nil, nil
   while true do
      local va, vb
      ka, va = next(a, ka)
      kb, vb = next(b, kb)
      if ka == nil or kb == nil then return ka == nil and kb == nil end
      if not rawequal(ka, kb) or not deep_eq(va, vb) then return false end
   end
end

local bad, errors_same, ok_cases = 0, 0, 0
for c = 1, CASES do
   local allow_bad = (c % 5 == 0)
   local args = gen(0, allow_bad)
   local ca = make_ca(outputs)
   -- fast path only
   set_mode(1)
   evlog = {}
   local okf, rf = pcall(fast_replace, ca, args)
   local logf = evlog
   -- reference
   evlog = {}
   local okr, rr = pcall(ref_replace, ca, args)
   local logr = evlog
   if okf ~= okr then
      bad = bad + 1; print('case ' .. c .. ': error outcome differs', okf, okr, tostring(rf), tostring(rr))
   elseif okf then
      ok_cases = ok_cases + 1
      if not deep_eq(rf, rr) then bad = bad + 1; print('case ' .. c .. ': results differ') end
      if table.concat(logf, ',') ~= table.concat(logr, ',') then
         bad = bad + 1; print('case ' .. c .. ': side effects differ: ' .. table.concat(logf, ',') .. ' | ' .. table.concat(logr, ','))
      end
   else
      errors_same = errors_same + 1
   end
   -- verify mode (fast + engine path, compared inside the hook code)
   set_mode(2)
   evlog = {}
   pcall(fast_replace, ca, args)
end
local mism, verified, fast, udne, impure, nan = get_stats()
print(string.format('%d cases: %d ok (results + side effects compared), %d error cases (both errored), %d differences', CASES, ok_cases, errors_same, bad))
print(string.format('hook counters: fast %d, verified %d, verify mismatches %d, same-type userdata not equal %d, NaN pairs %d',
      fast, verified, mism, udne, nan))
if bad > 0 or mism > 0 or impure > 0 then error('FAILED (pure cases)') end

-- verify with placeholders that are not pure (like ai.CALL(rng.get_int) / make_*_fn): both paths evaluate them, so
-- their values differ; that must be counted as impure, never as a mismatch
local VC = math.floor(CASES / 2)
for c = 1, VC do
   set_mode(2)
   evlog = {}
   pcall(fast_replace, make_ca(outputs), gen(0, false, true))
end
local mism2, verified2, _, _, impure2 = get_stats()
print(string.format('verify with impure placeholders: %d cases verified, mismatches %d, impure values %d',
      verified2 - verified, mism2 - mism, impure2 - impure))
if mism2 ~= mism or impure2 == impure then error('FAILED (impure cases)') end

-- planted bugs in the "engine": a changed copied value, and the same content in another iteration order
for _, bug in ipairs({ 'value', 'order' }) do
   ref_bug = bug
   local before = get_stats()
   for c = 1, VC do
      set_mode(2)
      evlog = {}
      pcall(fast_replace, make_ca(outputs), gen(0, false, true))
   end
   ref_bug = nil
   local after = get_stats()
   print(string.format('planted bug %-5s: %d verify mismatches', bug, after - before))
   if after == before then error('FAILED (planted bug ' .. bug .. ' not detected)') end
end
)LUA";

int main(int argc, char** argv) {
    if (argc < 2) { printf("usage: ai_rp_test <lua dll> [cases]\n"); return 2; }
    g_lua = LoadLibraryA(argv[1]);
    if (!g_lua) { printf("cannot load %s\n", argv[1]); return 2; }
#define G(n) *(FARPROC*)&n = GetProcAddress(g_lua, #n); if (!n) { printf("missing %s\n", #n); return 2; }
    G(luaL_newstate) G(luaL_openlibs) G(luaL_loadstring) G(lua_pcall) G(lua_tolstring) G(lua_pushcclosure) G(lua_setfield)
    G(lua_newuserdata) G(luaL_newmetatable) G(lua_setmetatable) G(lua_tonumber) G(lua_pushnumber) G(luaL_error) G(lua_getfenv)
    G(lua_setfenv) G(lua_rawgeti) G(lua_rawseti) G(lua_objlen) G(lua_pushstring)
#undef G
#define A(var, name) *(FARPROC*)&aif::var = GetProcAddress(g_lua, name); if (!aif::var) { printf("missing %s\n", name); return 2; }
    A(gettop, "lua_gettop") A(settop, "lua_settop") A(type, "lua_type") A(next_, "lua_next") A(pushnil, "lua_pushnil")
    A(pushvalue, "lua_pushvalue") A(getfield, "lua_getfield") A(settable, "lua_settable") A(createtable, "lua_createtable")
    A(touserdata, "lua_touserdata") A(getmetatable, "lua_getmetatable") A(rawequal, "lua_rawequal") A(equal, "lua_equal")
    A(insert, "lua_insert") A(remove_, "lua_remove") A(replace, "lua_replace") A(checkstack, "lua_checkstack")
    A(iscfunction, "lua_iscfunction") A(topointer, "lua_topointer")
    A(rawget_, "lua_rawget") A(tonumber_, "lua_tonumber") A(toboolean_, "lua_toboolean") A(tolstring_, "lua_tolstring")
    A(typename_, "lua_typename")
#undef A
    aif::vOk = true;
    aif::engPcall = test_pcall;
    aif::rpOrig = ref_call;
    lua_State* L = luaL_newstate();
    luaL_openlibs(L);
    luaL_newmetatable(L, "Placeholder");               // metatable: __index = itself, __eval = C function
    lua_pushcclosure(L, ph_eval, 0); lua_setfield(L, -2, "__eval");
    aif::pushvalue(L, -1); lua_setfield(L, -2, "__index");
    aif::settop(L, -2);
    luaL_newmetatable(L, "CA"); aif::settop(L, -2);
    lua_newuserdata(L, 8); lua_setfield(L, aif::GLOBALS, "_radiant_ai_INVALID_PLACEHOLDER");
    lua_pushcclosure(L, make_ph, 0); lua_setfield(L, aif::GLOBALS, "make_ph");
    lua_pushcclosure(L, make_ca, 0); lua_setfield(L, aif::GLOBALS, "make_ca");
    lua_pushcclosure(L, aif::hk_replace_placeholders, 0); lua_setfield(L, aif::GLOBALS, "fast_replace");
    lua_pushcclosure(L, set_mode, 0); lua_setfield(L, aif::GLOBALS, "set_mode");
    lua_pushcclosure(L, get_stats, 0); lua_setfield(L, aif::GLOBALS, "get_stats");
    lua_pushstring(L, argc > 2 ? argv[2] : "20000"); lua_setfield(L, aif::GLOBALS, "arg_cases");
    if (luaL_loadstring(L, kScript) != 0 || lua_pcall(L, 0, 0, 0) != 0) { printf("ERROR %s\n", lua_tolstring(L, -1, nullptr)); return 1; }
    printf("PASS\n");
    return 0;
}
