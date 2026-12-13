-- Offline test for stonehearth_expanded_bugfix formation_speed_nan (on by default; forum cross-check). Loads the REAL stock
-- ai/actions/walk_in_formation_action.lua (stonehearth.smod 1.1.0.949) twice, as stock and patched by stonehearth_expanded_bugfix_server.lua,
-- and drives stock's own start() trace callback: _get_intercept_speed -> math.min(speed, _max_patrol_speed) (:66) ->
-- _set_walk_speed -> mover:set_speed, recording the speed the mover gets.
--  A. 5,000 random leader / member positions and speeds (finite distances > 0): stock and patched give the mover the same
--     speed, bit for bit
--  B. the leader at its waypoint, the member elsewhere: +inf, capped by stock at :66: both the cap
--  C. both at their waypoints (0/0): stock gives the mover NaN (the bug); patched the patrol cap; log line 1st / 100th
--  D. a NaN leader speed: stock NaN, patched the cap
--  E. on by default; set false / a moved stock function: not applied (the other mod installed: applied, the other mod has no fix of this bug; best-of)
-- Usage: luarun.exe <lua dll> formation_speed_nan_test.lua <extracted stonehearth.smod root> <stonehearth_expanded_bugfix_server.lua> [mutation]
--   mutation = no_guard   the NaN check never fires: must FAIL
local ROOT, MOD_PATH, MUTATION = arg[1], arg[2], arg[3]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local FILE = 'stonehearth/ai/actions/walk_in_formation_action.lua'
local SRC, MOD_SRC = read(ROOT .. '/' .. FILE), read(MOD_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil
if MUTATION == 'no_guard' then
   local n
   MOD_SRC, n = MOD_SRC:gsub('      if speed ~= speed then                                          %-%- NaN', '      if false then')
   assert(n == 1, 'no_guard mutation did not apply')
elseif MUTATION then
   error('unknown mutation ' .. MUTATION)
end

local W = { log = {}, cfg = {} }
local function noop() end
local P = {}
P.__index = P
local function Point3(x, y, z) return setmetatable({ x = x, y = y, z = z }, P) end
function P:distance_to(o) local dx, dy, dz = self.x - o.x, self.y - o.y, self.z - o.z; return math.sqrt(dx * dx + dy * dy + dz * dz) end
P.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
_G.radiant = {
   class = function() local c = {}; c.__index = c; return c end,
   log = { create_logger = function() return setmetatable({}, { __index = function() return noop end }) end,
           write_ = function(_, _, m) W.log[#W.log + 1] = m end },
   util = { get_global_config = function(k, d) local v = W.cfg[(k:gsub('^mods%.stonehearth_expanded_bugfix%.', ''))]; if v == nil then return d end return v end },
   resources = { get_mod_list = function() return { 'radiant', 'stonehearth' } end, load_manifest = function(n) return { info = { namespace = n } } end },
   events = { listen = function(o, e, a, b) if e == 'radiant:required_loaded' then W.required_loaded = function() b(a) end end end },
   entities = {
      to_world_speed = function(s) return s * 2 end,
      get_world_location = function(e) return e.loc end,
      get_world_speed = function(e) return e.speed end,
      trace_grid_location = function(e) local t = {}; function t:on_changed(fn) W.on_changed = fn; return self end
         function t:push_object_state() return self end; return t end,
      exists_in_world = function() return true end,
   },
}
_G.stonehearth = { ai = { create_compound_action = function(_, cls)
   local f = { _base_action = cls }
   function f:execute() return self end
   return f
end, PREV = {} } }
_G._radiant = { om = { Entity = {} } }
local PATH = {}
_G.require = function(name)
   if name == 'constants' then return { patrolling = { MAX_PATROL_SPEED = 3 } } end
   if name == 'ai.actions.patrol_helpers' then return { get_next_path_point = function(e) return PATH[e] end } end
   error('not stubbed: require ' .. name)
end
local function load_action(prefix) return assert(loadstring((prefix or '') .. SRC, '@' .. FILE))() end
local function apply(opts)
   opts = opts or {}
   W.log, W.cfg = {}, opts.cfg or { formation_speed_nan = true }
   local fac = load_action(opts.moved and '\n')
   local stock = fac._base_action._get_intercept_speed
   radiant.mods = { load_script = function(p) if p == FILE then return fac end error('not stubbed ' .. p) end, require = function() return nil end }
   _G.aoc = opts.other_mod and {} or nil
   _G.stonehearth_expanded_bugfix = nil
   assert(loadstring(MOD_SRC, '@stonehearth/stonehearth_expanded/bugfix_server.lua'))()
   W.required_loaded()
   _G.aoc = nil
   return fac._base_action, stock
end
local function has(s) for _, l in ipairs(W.log) do if l:find(s, 1, true) then return true end end return false end
local function count(s) local n = 0 for _, l in ipairs(W.log) do if l:find(s, 1, true) then n = n + 1 end end return n end
local function expect(c, m) if not c then error('FAILED: ' .. m .. '\n  log: ' .. table.concat(W.log, ' / '), 2) end end

-- one trace step of a member following a leader: stock's start() trace callback (:46-68) with the given positions
local function step(cls, leader_loc, leader_wp, member_loc, member_wp, leader_speed)
   local leader = { loc = leader_loc, speed = leader_speed, is_valid = function() return true end }
   local member = { loc = member_loc }
   local set
   member.add_component = function(_, name)
      assert(name == 'stonehearth:pathfinder')
      return { get_mover = function() return { set_speed = function(_, s) set = s end } end }
   end
   PATH[leader] = leader_wp
   local a = setmetatable({}, cls)
   a._max_patrol_speed = radiant.entities.to_world_speed(3)
   a._entity, a._leader, a._leader_waypoint, a._member_waypoint = member, leader, leader_wp, member_wp
   local aborted
   cls.start(a, { abort = function(_, why) aborted = why end }, member, { leader = leader })
   W.on_changed()
   return set, aborted
end
local function same(a, b) return (a ~= a and b ~= b) or a == b end
local CAP = 6

-- E
local D0, d0_fn = apply({ cfg = {} })
expect(has('formation_speed_nan: applied') and D0._get_intercept_speed ~= d0_fn, 'E: applied by default')
local S, stock_fn = apply({ cfg = { formation_speed_nan = false } })
expect(has('formation_speed_nan: NOT applied (off (mods.stonehearth_expanded_bugfix.formation_speed_nan = false; default true))') and S._get_intercept_speed == stock_fn, 'E: off when set false')
local A2, f2 = apply({ other_mod = true })
expect(has('formation_speed_nan: applied') and A2._get_intercept_speed ~= f2, 'E: the other mod: applied (the other mod has no fix of this bug)')
local M2, f3 = apply({ moved = true })
expect(has('formation_speed_nan: NOT applied (WalkInFormation is not the stock one') and M2._get_intercept_speed == f3, 'E: moved')
local M, mstock = apply()
expect(has('formation_speed_nan: applied') and M._get_intercept_speed ~= mstock, 'patched')

-- A
math.randomseed(949)
for i = 1, 5000 do
   local function r() return Point3(math.random(-200, 200) + math.random(), math.random(0, 40), math.random(-200, 200) + math.random()) end
   local lwp, mwp = r(), r()
   local lloc, mloc = r(), r()
   local sp = math.random() * 8
   local s1 = step(S, lloc, lwp, mloc, mwp, sp)
   local s2 = step(M, lloc, lwp, mloc, mwp, sp)
   expect(s1 == s1 and same(s1, s2), 'A: same speed for finite cases (' .. i .. '): ' .. tostring(s1) .. ' / ' .. tostring(s2))
end
expect(count('formation_speed_nan:') == 1, 'A: no NaN log line')
print('A ok')
-- B
do
   local wp = Point3(10, 0, 10)
   local s1 = step(S, wp, wp, Point3(0, 0, 0), Point3(3, 0, 4), 2)
   local s2 = step(M, wp, wp, Point3(0, 0, 0), Point3(3, 0, 4), 2)
   expect(s1 == CAP and s2 == CAP, 'B: leader arrived, member not: the cap in both (' .. tostring(s1) .. ', ' .. tostring(s2) .. ')')
end
print('B ok')
-- C
do
   local lwp, mwp = Point3(10, 0, 10), Point3(12, 0, 10)
   local s1 = step(S, lwp, lwp, mwp, mwp, 2)
   local s2 = step(M, lwp, lwp, mwp, mwp, 2)
   expect(s1 ~= s1, 'C: stock gives the mover NaN (the bug): ' .. tostring(s1))
   expect(s2 == CAP, 'C: patched gives the patrol cap: ' .. tostring(s2))
   expect(count('got a NaN formation speed') == 1 and has('(1 times)'), 'C: one log line')
   for _ = 2, 100 do step(M, lwp, lwp, mwp, mwp, 2) end
   expect(count('got a NaN formation speed') == 2 and has('(100 times)'), 'C: the 100th logged')
end
print('C ok')
-- D
do
   local s1 = step(S, Point3(0, 0, 0), Point3(5, 0, 0), Point3(1, 0, 0), Point3(6, 0, 0), 0 / 0)
   local s2 = step(M, Point3(0, 0, 0), Point3(5, 0, 0), Point3(1, 0, 0), Point3(6, 0, 0), 0 / 0)
   expect(s1 ~= s1 and s2 == CAP, 'D: NaN leader speed: stock NaN, patched the cap (' .. tostring(s1) .. ', ' .. tostring(s2) .. ')')
end
print('D ok')
print('PASS')
