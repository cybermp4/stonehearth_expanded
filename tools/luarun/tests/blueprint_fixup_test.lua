-- Offline test for stonehearth_expanded_bugfix blueprint_fixup_nil (on by default, error path) and blueprint_bid_ge (on by default, ids); forum
-- cross-check 2b #10. Loads the REAL stock services/server/building/building_service.lua (stonehearth.smod 1.1.0.949) and
-- runs its _fixup_bidcount (:33-45) as stock and as patched by stonehearth_expanded_bugfix_server.lua (applied when the file loads, as
-- in game, where the building service is made in stonehearth's radiant:init). Saved blueprints: a number map whose each()
-- walks in insertion order; a blueprint entity answers is_valid / get(component) / get_bid like the engine's.
--  A. 2,000 random sets of good blueprints and next ids: patched (skip on) = stock, the same _next_id
--  B. a gone blueprint / one without the component / one without a bid, among good ones: stock raises (the error that ends
--     service creation); patched skips it, logs it, and gets the _next_id stock gets without that entry; the entry stays
--  C. blueprint_bid_ge: a bid equal to _next_id: stock leaves _next_id (the next new blueprint gets that bid again);
--     patched bumps it; alone (skip off) a bad entry still raises as in stock
--  D. reported by required_loaded: applied at load (and "late" when the building service already existed)
--  E. both on by default; both set off / a moved stock function: not applied (the other mod installed: applied, the other mod has no fix of this bug; best-of)
-- Usage: luarun.exe <lua dll> blueprint_fixup_test.lua <extracted stonehearth.smod root> <stonehearth_expanded_bugfix_server.lua> [mutation]
--   mutation = no_skip   the skip path is never taken: must FAIL
local ROOT, MOD_PATH, MUTATION = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local FILE = 'stonehearth/services/server/building/building_service.lua'
local SRC, MOD_SRC = read(ROOT .. '/' .. FILE), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
if MUTATION == 'no_skip' then
   local n
   MOD_SRC, n = MOD_SRC:gsub('         if skip then\n            local okv, valid', '         if false then\n            local okv, valid')
   assert(n == 1, 'no_skip mutation did not apply')
elseif MUTATION then
   error('unknown mutation ' .. MUTATION)
end

local W = { log = {}, cfg = {} }
local function noop() end
_G.class = function() local c = {}; c.__index = c; return c end
_G._radiant = { csg = { Cube3 = {}, Region3 = {}, Point3 = {}, Point2 = {} }, sim = {} }
_G.require = function(name)
   if name:find('^lib%.') or name:find('^components%.') then return setmetatable({}, { __index = function() return noop end }) end
   error('not stubbed: require ' .. name)
end
_G.radiant = {
   validator = {},
   log = { create_logger = function() return setmetatable({}, { __index = function() return noop end }) end,
           write_ = function(_, _, m) W.log[#W.log + 1] = m end },
   util = { get_global_config = function(k, d) local v = W.cfg[(k:gsub('^mods%.stonehearth_expanded_bugfix%.', ''))]; if v == nil then return d end return v end },
   resources = { get_mod_list = function() return W.mods or { 'radiant', 'stonehearth' } end, load_manifest = function(n) return { info = { namespace = n } } end },
   events = { listen = function(o, e, a, b) if e == 'radiant:required_loaded' then W.required_loaded = function() b(a) end end end },
}
local function load_service(prefix) return assert(loadstring((prefix or '') .. SRC, '@' .. FILE))() end
local function apply(opts)
   opts = opts or {}
   W.log, W.cfg, W.mods = {}, opts.cfg or { blueprint_fixup_nil = true, blueprint_bid_ge = false }, opts.mods
   local BS = load_service(opts.moved and '\n')
   local stock = BS._fixup_bidcount
   radiant.mods = { require = function(p) if p == 'stonehearth.services.server.building.building_service' then return BS end return nil end,
                    load_script = function(p) error('not stubbed ' .. p) end }
   _G.stonehearth = opts.late and { building = {} } or {}
   _G.aoc, _G.stonehearth_expanded_bugfix = nil, nil
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()       -- applies blueprint_fixup at load
   W.required_loaded()
   return BS, stock
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function count(s) local n = 0 for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

-- engine stand-ins: a blueprint entity (good: a component with a bid) and a gone one
local function blueprint(bid, kind)
   local e = { kind = kind or 'good' }
   function e:is_valid() return self.kind ~= 'gone' end
   function e:get(name)
      assert(name == 'stonehearth:build2:blueprint')
      if self.kind == 'gone' or self.kind == 'no_component' then return nil end
      return { get_bid = function() if self.kind == 'no_bid' then return nil end return bid end }
   end
   return e
end
local function service(list, next_id)
   local map = { list = list }
   function map:each()
      local i = 0
      return function() i = i + 1; local x = self.list[i]; if x then return x[1], x[2] end end
   end
   return { _sv = { blueprints = map, _next_id = next_id } }
end
local function run(BS, list, next_id)
   local s = service(list, next_id)
   local ok, err = pcall(BS._fixup_bidcount, s)
   return ok, s._sv._next_id, err
end

-- E
local D0, dfn = apply({ cfg = {} })
expect(has('blueprint_fixup: applied at load (skip bad blueprints, bid >= next id)') and D0._fixup_bidcount ~= dfn, 'E: both applied by default')
local S, sfn = apply({ cfg = { blueprint_fixup_nil = false, blueprint_bid_ge = false } })
expect(has('blueprint_fixup: NOT applied (off (mods.stonehearth_expanded_bugfix.blueprint_fixup_nil = false; ids: mods.stonehearth_expanded_bugfix.blueprint_bid_ge = false; both default true))') and S._fixup_bidcount == sfn, 'E: off when both set false')
local A2, f2 = apply({ mods = { 'radiant', 'stonehearth', 'aoc' } })
expect(has('blueprint_fixup: applied at load') and A2._fixup_bidcount ~= f2, 'E: the other mod in the mod list: applied (the other mod has no fix of this bug)')
local M2, f3 = apply({ moved = true })
expect(has('blueprint_fixup: NOT applied (BuildingService:_fixup_bidcount is not the stock one') and M2._fixup_bidcount == f3, 'E: moved')
print('E ok')
-- D
local M, mfn = apply()
expect(has('blueprint_fixup: applied at load (skip bad blueprints)') and not has('(late') and M._fixup_bidcount ~= mfn, 'D: applied at load')
apply({ late = true })
expect(has('blueprint_fixup: applied at load (skip bad blueprints) (late: the building service already existed'), 'D: late note')
print('D ok')
-- A
math.randomseed(949)
for i = 1, 2000 do
   local list, n = {}, math.random(0, 30)
   for k = 1, n do list[k] = { 1000 + k, blueprint(math.random(1, 60)) } end
   local nx = math.random(1, 60)
   local ok1, n1 = run(S, list, nx)
   local ok2, n2 = run(M, list, nx)
   expect(ok1 and ok2 and n1 == n2, 'A: same _next_id (' .. i .. '): ' .. tostring(n1) .. ' / ' .. tostring(n2))
end
expect(count('blueprint_fixup_nil:') == 0, 'A: no skip lines')
print('A ok')
-- B
for _, kind in ipairs({ 'gone', 'no_component', 'no_bid' }) do
   local list = { { 1, blueprint(3) }, { 2, blueprint(nil, kind) }, { 3, blueprint(9) } }
   local ok1, _, err = run(S, list, 2)
   expect(not ok1 and tostring(err):find('attempt to', 1, true), 'B ' .. kind .. ': stock raises: ' .. tostring(err))
   local ok2, n2 = run(M, list, 2)
   local okr, nr = run(S, { list[1], list[3] }, 2)
   expect(ok2 and okr and n2 == nr and n2 == 10, 'B ' .. kind .. ': patched skips it and gets stock\'s id without it: ' .. tostring(n2))
   expect(#list == 3, 'B: the entry stays in the save')
end
expect(count('blueprint_fixup_nil: saved blueprint 2') == 3, 'B: each skip logged')
print('B ok')
-- C
do
   local list = { { 1, blueprint(7) } }
   local _, n1 = run(S, list, 7)
   expect(n1 == 7, 'C: stock leaves _next_id at the bid (a twin comes next): ' .. tostring(n1))
   local G = apply({ cfg = { blueprint_bid_ge = true, blueprint_fixup_nil = false } })
   expect(has('blueprint_fixup: applied at load (bid >= next id)'), 'C: ge alone applied')
   local _, n2 = run(G, list, 7)
   expect(n2 == 8, 'C: ge bumps it past: ' .. tostring(n2))
   local ok3 = run(G, { { 1, blueprint(nil, 'gone') } }, 1)
   expect(not ok3, 'C: ge alone keeps stock\'s error on a bad entry')
   local GB = apply({ cfg = { blueprint_bid_ge = true, blueprint_fixup_nil = true } })
   expect(has('blueprint_fixup: applied at load (skip bad blueprints, bid >= next id)'), 'C: both applied')
   local ok4, n4 = run(GB, { { 1, blueprint(nil, 'gone') }, { 2, blueprint(5) } }, 5)
   expect(ok4 and n4 == 6, 'C: both: skip and bump: ' .. tostring(n4))
   for i = 1, 500 do                                                 -- ge only differs when a bid equals _next_id
      local l2, nx = {}, math.random(1, 20)
      for k = 1, math.random(0, 10) do l2[k] = { k, blueprint(math.random(1, 20)) } end
      local _, a = run(S, l2, nx)
      local _, b = run(GB, l2, nx)
      local tie = false
      local cur = nx
      for _, x in ipairs(l2) do local bid = x[2]:get('stonehearth:build2:blueprint'):get_bid(); if bid == cur then tie = true end; if bid >= cur then cur = bid + 1 end end
      expect(tie or a == b, 'C: without a tie ge = stock (' .. i .. ')')
      expect(b == cur, 'C: ge = the >= rule (' .. i .. ')')
   end
end
print('C ok')
print('PASS')
